import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/addons/addon_versions.dart';
import '../../services/bulk_update_check.dart';
import '../../services/launch_update_check.dart';
import '../../services/log/logger.dart';
import '../../services/origin_write.dart';
import '../../services/update_check_run.dart';
import '../../utils/addon_providers.dart';
import '../../utils/state_providers.dart';
import 'update_check_feedback.dart';

/// Runs the whole-library update check once at startup, when the user has asked
/// for it.
///
/// **It checks; it never updates anything.** Applying an update overwrites a
/// live install, and in a scene with no standard the person who has to
/// understand and repair a bad one has to be at the keyboard when it happens.
/// So the automatic half stops at drawing badges — see
/// `docs/applying-updates.md` §7.
///
/// **Where it is mounted is part of the design.** The check is started by
/// nobody and outlives whatever the user does next, so it cannot be owned by a
/// page: the pages are keyed `AnimatedSwitcher` children with no keep-alive.
/// This wraps the switcher instead, like `DownloadQueueHost` and
/// `LibraryActionsHost`, which runs the *manual* check. Unlike those it raises
/// no dialog, so it does not need to sit below the `Navigator`.
///
/// **It shares [libraryCheckRunningProvider] with the manual check**: whichever
/// is running, the other does not start, since two passes would race their
/// results into one map.
///
/// **It never opens the bulk resolution screen.** The manual check does, when
/// the pass turned up mods whose tracking could be sorted out — but that screen
/// is a modal, and one thrown over an app the user has just opened is the
/// interruption the whole notification-or-screen arrangement exists to avoid.
/// It stays reachable from the Updates page's *Pick the files one by one* and
/// *Sort out tracking…*: the screen rebuilds itself from the records this pass
/// leaves behind and therefore costs no second request.
///
/// **It waits for the library rather than for a timer.** The plan is derived
/// from the scan `ModsScreen` runs on the way in, so it is empty until that
/// lands and empty forever for a library with no tracked mods or addons — which is why
/// there is no "has the scan finished" condition here. The first plan with
/// anything checkable in it is the signal — and it is also where the startup
/// moment *ends*, including when the setting was off, so that switching it on
/// mid-session takes effect at the next start rather than at the next rescan.
class LaunchUpdateCheckHost extends ConsumerStatefulWidget {
  const LaunchUpdateCheckHost({
    super.key,
    required this.child,
    this.updateFetcher,
    this.updatesFetcher,
    this.originWriter,
  });

  final Widget child;

  /// Injected only by tests. Defaults to the shared GameBanana client, which a
  /// widget test must not be allowed to reach — the same seam
  /// `LibraryActionsHost` carries for the manual check.
  final ModRecordFetcher? updateFetcher;

  /// Injected only by tests, for the same reason: the second phase, asking each
  /// flagged mod's release feed which files shipped together.
  final ModUpdatesFetcher? updatesFetcher;

  /// Injected only by tests: the pass saves page titles on the sidecars, and a test must not reach a library.
  final OriginWriter? originWriter;

  @override
  ConsumerState<LaunchUpdateCheckHost> createState() =>
      _LaunchUpdateCheckHostState();
}

class _LaunchUpdateCheckHostState extends ConsumerState<LaunchUpdateCheckHost> {
  /// Whether the startup moment has passed.
  ///
  /// Set **before** the first await rather than after the pass returns: the
  /// library is rescanned on a favourite, an import, a rename and a resolve,
  /// and each rescan rebuilds the plan and fires the listener below. Setting it
  /// afterwards would let an ordinary afternoon issue the batch a dozen times,
  /// and would let two passes overlap and race their results into one map.
  ///
  /// It is set even when the check was **switched off**, which is
  /// [LaunchCheckAction.close] — see there for why the moment has to end either
  /// way.
  bool _windowClosed = false;

  @override
  void initState() {
    super.initState();
    // Whatever the plan already holds, rather than only the next change to it.
    // A hot reload rebuilds this host under a library that was scanned long
    // ago, and reacting only to changes would mean the check never runs.
    //
    // **After the frame, not during it.** The pass writes to providers, and
    // Riverpod refuses that while the tree is building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_maybeRun(ref.read(canCheckLibraryProvider)));
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(
      canCheckLibraryProvider,
      (_, hasWork) => unawaited(_maybeRun(hasWork)),
    );
    return widget.child;
  }

  Future<void> _maybeRun(bool hasWork) async {
    final action = launchCheckAction(
      enabled: ref.read(updateCheckOnLaunchProvider),
      windowClosed: _windowClosed,
      hasWork: hasWork,
    );
    if (action == LaunchCheckAction.wait) return;
    _windowClosed = true;
    if (action == LaunchCheckAction.close) return;
    // A check the user started already answers the same question.
    final running = ref.read(libraryCheckRunningProvider.notifier);
    if (running.state) return;

    final BulkUpdateCheckOutcome outcome;
    final AddonCheck addons;
    final plan = ref.read(bulkUpdateCheckPlanProvider);
    running.state = true;
    final progress = ref.read(libraryCheckProgressProvider.notifier);
    final checks = ref.read(modUpdateChecksProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    final start = updateCheckStart(container);
    try {
      // The addons' pages side by side with the mods: neither waits for the other's requests. It never throws.
      final addonCheck = checkAddons(container);
      outcome = await runLibraryUpdateCheck(
        plan: plan,
        client: ref.read(gameBananaClientProvider),
        fetch: widget.updateFetcher,
        fetchUpdates: widget.updatesFetcher,
        onProgress: (reached) => progress.state = reached,
      );
      addons = await addonCheck;
      // Before the progress is cleared, so a mod the check reached never reads unchecked in between.
      checks.state = mergedChecks(checks.state, outcome, keep: changedDuringCheck(container, start));
    } catch (e) {
      // Silent, and deliberately. Nobody asked for this pass, so a failure is
      // not something the user has to act on — and the commonest cause by far
      // is starting the app offline. A card saying "couldn't check for updates"
      // on every offline launch is what gets the setting switched off. The
      // All mods table's Check all for updates is the one that reports, and it
      // is one click away.
      Logger('update.check').warning('startup check failed', error: e);
      return;
    } finally {
      // Unconditional: the controller outlives this host, and a flag left set would disable every check.
      progress.state = const {};
      running.state = false;
    }

    if (!mounted) return;
    final records = ref.read(modUpdateRecordsProvider.notifier);
    records.state = mergedRecords(records.state, outcome);
    if (outcome.abortedBy == null && (plan.hasWork || addons.notChecked.isEmpty)) {
      ref.read(libraryCheckedAtProvider.notifier).state = DateTime.now();
    }
    await rememberDownloadNamesFrom(ref, outcome.records, writer: widget.originWriter);

    // Only when it found something. The badges carry the answer either way, and
    // this pass has no press behind it to justify a card that says "nothing".
    if (!mounted) return;
    final found = launchCheckFindings(outcome);
    if (found != null) showLaunchUpdateCheckOutcome(context, outcome, found);
    reportAddonUpdates(context, addons.updates);
  }
}

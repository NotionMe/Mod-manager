import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../models/gamebanana/gb_exceptions.dart';
import '../../services/addons/addon_catalog.dart';
import '../../services/bulk_update_check.dart';
import '../../utils/addon_providers.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';

/// What a whole-library update check reports back, as one line.
///
/// A notification rather than a dialog, matching the bulk "assume current" action:
/// the *result* of a check is already on the cards as badges, so a modal would
/// stand between the user and the thing they pressed the button to see. What
/// the line has to carry is only what the badges cannot — how many mods were
/// looked at, and whether any could not be.
///
/// The three-way split matters more than it looks. "No updates" and "no updates
/// among the eleven mods we could actually reach" are different statements, and
/// reporting the second as the first is how a network failure turns into false
/// reassurance across a whole library.
///
/// [retry] runs the check again, offered when some mods could not be reached, unless the pass was stopped by
/// GameBanana's rate limit, which an immediate second press would only run into again.
///
/// [onlyAddons] is a check with no mod in it, which then says nothing about how many mods it covered.
void showUpdateCheckOutcome(
  BuildContext context,
  BulkUpdateCheckOutcome outcome, {
  VoidCallback? retry,
  bool onlyAddons = false,
}) {
  final loc = context.loc;
  String plural(String key, int count) => _plural(loc, key, count);

  final found = outcome.updatesFound;
  final incomplete = outcome.failed.isNotEmpty;

  // Each half is pluralised on its own count rather than composed into a third
  // string with two counts in it: `{count} updates found — {failed} mods
  // couldn't be checked` reads "1 updates found — 1 mods" the moment either
  // lands on one, and this app pluralises every other counted string.
  //
  // **"No updates found" is reserved for a check that finished.** When some
  // mods could not be reached, finding nothing among the rest is a different
  // statement, and the headline has to make that difference itself — a
  // reassuring title with the caveat demoted to the body is the false
  // reassurance this whole three-way split exists to prevent.
  final title = switch ((found, incomplete)) {
    (> 0, _) => plural('mods.update.bulk_found', found),
    (_, true) => loc.t('mods.update.bulk_none_partial'),
    _ => loc.t('mods.update.bulk_none'),
  };
  // How many mods were looked at is the half the badges cannot show, which is
  // what the body is for, unless some could not be.
  final body = onlyAddons
      ? _addonNames(ProviderScope.containerOf(context, listen: false).read(addonModsProvider).keys.toList())
      : incomplete
      ? plural('mods.update.bulk_failed', outcome.failed.length)
      : plural('mods.update.bulk_checked', outcome.checks.length);
  final kind = switch ((found, incomplete)) {
    (> 0, _) => NotificationKind.update,
    (_, true) => NotificationKind.warning,
    _ => NotificationKind.note,
  };

  // No portrait: this is about a count across the whole library, and one
  // arbitrary face would claim the message is about that mod.
  context.notify.show(
    kind,
    title,
    body: body,
    actions: [
      if (found > 0) reviewUpdatesAction(context),
      if (incomplete && retry != null && outcome.abortedBy is! GbRateLimitException) retryAction(loc, retry),
    ],
  );
}

/// Review, which opens the Updates page, for a card that found newer files.
NotificationAction reviewUpdatesAction(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  return NotificationAction(context.loc.t('notifications.actions.review'), () {
    // A mod's page would otherwise cover the Updates page.
    container.read(openModPageProvider.notifier).state = null;
    container.read(destinationProvider.notifier).state = AppDestination.updates;
  });
}

/// Says which of the addons a check found an update for, with Review to their page.
/// A check of the library reports them on a card of their own, since the Updates page doesn't list them.
void reportAddonUpdates(BuildContext context, List<AddonId> updates) {
  if (updates.isEmpty) return;
  final container = ProviderScope.containerOf(context, listen: false);
  context.notify.updateAvailable(
    _plural(context.loc, 'addons.updates_found', updates.length),
    body: _addonNames(updates),
    actions: [
      NotificationAction(
        context.loc.t('notifications.actions.review'),
        () => openAddon(container, updates.first),
      ),
    ],
  );
}

/// Says which addons a check couldn't reach, and offers [retry], as [showUpdateCheckOutcome] does for mods.
void reportAddonsNotChecked(
  AppLocalizations loc,
  NotificationCenter notify,
  List<AddonId> addons,
  Object? error, {
  required VoidCallback retry,
}) => notify.warning(
      _plural(loc, 'addons.not_checked', addons.length),
      body: _addonNames(addons),
      actions: [if (error is! GbRateLimitException) retryAction(loc, retry)],
    );

String _addonNames(List<AddonId> addons) => [for (final id in addons) addonCatalog[id]!.name].join(', ');

/// What the **opt-in startup check** reports, and it reports only findings.
///
/// A second function rather than a flag on the one above, because the two
/// differ in the thing that matters: this one is raised for a pass the user did
/// not start. So the failure and the nothing-found branches are absent by
/// construction rather than by a condition someone could later relax — see
/// `launchCheckFindings`, which is what decides that this is called at all.
///
/// The body says *when* the check happened rather than only how many mods it
/// covered. A card nobody pressed for has to explain its own presence, and "at
/// startup" is the whole explanation.
void showLaunchUpdateCheckOutcome(
  BuildContext context,
  BulkUpdateCheckOutcome outcome,
  int found,
) {
  final loc = context.loc;
  context.notify.updateAvailable(
    _plural(loc, 'mods.update.bulk_found', found),
    body: _plural(loc, 'mods.update.launch_checked', outcome.checks.length),
    actions: [reviewUpdatesAction(context)],
  );
}

String _plural(AppLocalizations loc, String key, int count) =>
    loc.plural(key, count, params: {'count': '$count'});

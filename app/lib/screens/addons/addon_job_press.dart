import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/button_working.dart';
import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gb_exceptions.dart';
import '../../services/addons/addon_catalog.dart';
import '../../services/addons/addon_copies.dart';
import '../../services/addons/addon_jobs.dart';
import '../../services/addons/addon_report.dart';
import '../../services/addons/addon_switch.dart';
import '../../services/addons/addon_versions.dart';
import '../../services/api_service.dart';
import '../../services/archive_service.dart';
import '../../services/backup/snapshot_service.dart';
import '../../services/download/download_exceptions.dart';
import '../../services/import_result.dart';
import '../../services/log/logger.dart';
import '../../services/mod_manager_service.dart' show DeleteOutcome;
import '../../services/space_shortfall.dart';
import '../../services/update_apply/update_applier.dart';
import '../../utils/addon_providers.dart';
import '../../utils/f10_reminder.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../components/import_failure_message.dart';
import '../components/network_link_notice.dart';
import '../components/update_check_feedback.dart';
import '../dialogs/delete_mod_dialog.dart';
import '../dialogs/update_failure_message.dart';
import 'addon_press.dart';

final Logger _log = Logger('addons');

/// The key that switches RabbitFX's Remove censoring in game.
const removeCensoringKey = r'\';

/// Opens a new issue about a version of the addon [id] that Zenith doesn't support, in the browser ([addonReportUrl]).
Future<void> reportAddon(
  AppLocalizations loc,
  NotificationCenter notify,
  AddonId id, {
  required String? version,
  required List<String> files,
  required bool noOutlines,
  NotificationUrlOpener? opener,
}) => openUrlOrReport(
  loc,
  notify,
  '${addonReportUrl(id, version: version, files: files, noOutlines: noOutlines)}',
  opener: opener,
);

/// The buttons and switches of the Addons page and its settings windows that start a job, and what each says when it ends.
///
/// It holds nothing of the page, since a job goes on after the page is left.
/// A download that failed or a version that isn't supported goes to [addonTroubleProvider], which the addon's card shows.
/// For a setting it goes to [noOutlinesTroubleProvider] while the settings window is open.
/// The rest is said on a card in the corner.
class AddonJobPress {
  /// [urlOpener] opens Report on GitHub's link. Injected only by tests.
  AddonJobPress.of(BuildContext context, {this.urlOpener})
    : _container = ProviderScope.containerOf(context, listen: false),
      _notify = context.notify,
      _loc = context.loc,
      _navigator = Navigator.of(context, rootNavigator: true);

  final ProviderContainer _container;
  final NotificationCenter _notify;
  final AppLocalizations _loc;
  final NavigatorState _navigator;
  final NotificationUrlOpener? urlOpener;

  Future<void> install(AddonId id) =>
      _run(id, AddonWorkKind.installing, () => installAddon(_container, id));

  Future<void> update(AddonId id) =>
      _run(id, AddonWorkKind.updating, () => updateAddon(_container, id));

  Future<void> goBack(AddonId id) =>
      _run(id, AddonWorkKind.restoring, () => restoreAddon(_container, id));

  /// Moves [copies] one after another. One that fails doesn't stop the next.
  Future<void> move(List<AddonCopy> copies) async {
    for (final copy in copies) {
      await _run(
        copy.id,
        AddonWorkKind.moving,
        () => moveCopy(_container, copy),
      );
    }
  }

  Future<void> uninstall(AddonId id) async {
    final mod = _container.read(addonModsProvider)[id];
    if (mod == null || _busy(id)) return;
    _leave(id, null);
    try {
      final outcome = await uninstallAddon(_container, id);
      if (outcome == null) return;
      await reportModDelete(
        outcome,
        mod: mod.copyWith(name: _nameOf(id)),
        loc: _loc,
        notify: _notify,
        navigator: _navigator,
        // The job has read the library and forgotten the addon.
        onDeleted: () {},
        deleteForGood: () => uninstallAddon(_container, id, forGood: true),
      );
    } catch (e, stack) {
      _log.error(
        'addon not uninstalled',
        error: e,
        stack: stack,
        fields: {'addon': id.key},
      );
      _fail(
        id,
        AddonWorkKind.uninstalling,
        _loc.t('addons.why.file'),
        error: e,
      );
    }
  }

  /// Changes one of RabbitFX's settings, with [set] as its job.
  Future<void> setRabbitFx(
    Future<AddonOutcome> Function(ProviderContainer container, bool on) set, {
    required bool on,
  }) async {
    const id = AddonId.rabbitFx;
    if (_busy(id)) return;
    await _say(id, AddonWorkKind.saving, await set(_container, on));
  }

  /// Changes settings of HideUID or Agent Viewer. A press waits for the one before it, as [setConfigSettings] says.
  Future<void> setConfig(
    AddonId id,
    AddonSettings Function(AddonSettings now) change,
  ) async => _say(
    id,
    AddonWorkKind.saving,
    await setConfigSettings(_container, id, change),
  );

  /// Turns Censor Remover's No Outlines on or off.
  ///
  /// The settings window shows how that goes. When it is closed meanwhile, a card in the corner says how it ended.
  Future<void> setOutlinesGone({required bool on}) async {
    const id = AddonId.censorRemover;
    if (_busy(id)) return;
    _container.read(noOutlinesTroubleProvider.notifier).state = null;
    final outcome = await setNoOutlines(_container, on);
    if (outcome is! AddonDone) return _say(id, AddonWorkKind.saving, outcome);

    // An update no longer needs the file that Zenith doesn't know, or has a newer one to take.
    if (_container.read(addonTroubleProvider)[id] case AddonRefused(
      noOutlines: true,
    )) {
      _leave(id, null);
    }
    if (on && !_settingsOpen(id)) await _sayOutlinesGone(id);
  }

  /// Report on GitHub, for a No Outlines file that isn't supported.
  Future<void> reportNoOutlines(AddonRefused refused) => reportAddon(
    _loc,
    _notify,
    AddonId.censorRemover,
    version: pickNoOutlinesFile(
      _container
          .read(addonPagesProvider)
          .of(AddonId.censorRemover)
          .page
          ?.currentFiles,
    )?.version,
    files: refused.files,
    noOutlines: true,
    opener: urlOpener,
  );

  /// Check now: reads the page of every addon again.
  /// A page that couldn't be read is said, and its card keeps what it had. An update shows on its card.
  Future<void> checkNow(WorkSpan work) async {
    final check = await work(() => checkAddons(_container));
    if (check.notChecked.isEmpty) return;
    reportAddonsNotChecked(
      _loc,
      _notify,
      check.notChecked,
      check.error,
      retry: () => unawaited(checkNow(noWorkSpan)),
    );
  }

  /// The banner's Not now.
  Future<void> hideBanner() async {
    if (await hideAddonBanner(_container)) return;
    _notify.error(_loc.t('addons.adopt.hide_failed'), body: _recordWhy);
  }

  bool _settingsOpen(AddonId id) =>
      _container.read(addonSettingsOpenProvider) == id;

  bool _busy(AddonId id) => _container.read(addonWorkProvider).containsKey(id);

  Future<void> _run(
    AddonId id,
    AddonWorkKind kind,
    Future<AddonOutcome> Function() job,
  ) async {
    if (_busy(id)) return;
    _leave(id, null);
    await _say(id, kind, await job());
  }

  /// Leaves [trouble] on the card of [id], or clears what was there.
  void _leave(AddonId id, AddonTrouble? trouble) {
    final left = _container.read(addonTroubleProvider.notifier);
    left.state = {...left.state}..remove(id);
    if (trouble != null) left.state = {...left.state, id: trouble};
  }

  Future<void> _say(
    AddonId id,
    AddonWorkKind kind,
    AddonOutcome outcome,
  ) async {
    switch (outcome) {
      case AddonCancelled():
        return;
      case AddonUnsupported(:final files, :final noOutlines):
        _leaveOrSay(id, kind, AddonRefused(files, noOutlines: noOutlines));
      case AddonDone(:final turnedOn, :final notTrashed):
        if (turnedOn case AddonNotTurnedOn(:final reason)) {
          await _sayNotOn(id, reason);
        }
        if (notTrashed case (:final mod, :final outcome)?) {
          await _sayNotTrashed(mod, outcome);
        }
      case AddonFailed(:final why, :final error):
        _sayFailed(id, kind, why, error);
    }
  }

  /// Leaves [trouble] where its button is: on the addon's card, or for a setting in the settings window.
  void _leaveOrSay(AddonId id, AddonWorkKind kind, AddonTrouble trouble) {
    if (!kind.isSetting) return _leave(id, trouble);
    if (_settingsOpen(id)) {
      _container.read(noOutlinesTroubleProvider.notifier).state = trouble;
      return;
    }
    _notify.error(
      _loc.t('addons.set.no_outlines_still_off'),
      body: _loc.t(switch (trouble) {
        AddonNotDownloaded() => 'addons.install_not_downloaded',
        AddonRefused() => 'addons.set.no_outlines_unsupported',
      }),
      actions: [
        switch (trouble) {
          AddonNotDownloaded() => retryAction(
            _loc,
            () => unawaited(setOutlinesGone(on: true)),
          ),
          AddonRefused() => NotificationAction(
            _loc.t('addons.report'),
            () => unawaited(reportNoOutlines(trouble)),
          ),
        },
      ],
    );
  }

  /// Says that No Outlines is on, and to press F10 when the game runs.
  Future<void> _sayOutlinesGone(AddonId id) async {
    final mod = _container.read(addonModsProvider)[id];
    if (mod == null) return;
    final name = _loc.t('addons.set.no_outlines');
    final said = await remindF10(
      _container,
      _notify,
      _loc,
      mod.copyWith(name: name),
      turnedOn: true,
      switchedOthersOff: false,
    );
    if (said) return;
    _notify.done(
      _loc.t('notifications.f10.on_title', params: {'name': name}),
      body: _nameOf(id),
    );
  }

  Future<void> _sayNotOn(AddonId id, AddonNotOnReason reason) async {
    final name = _nameOf(id);
    void other() => _notify.error(
      _loc.t('addons.not_turned_on_title', params: {'name': name}),
      body: _loc.t('addons.not_turned_on_body'),
    );
    switch (reason) {
      // It has a card of its own.
      case AddonNotOnReason.shaderFiles:
        return;
      case AddonNotOnReason.networkFolder:
        reportNetworkLinkRefused(_loc, _notify, [name]);
      case AddonNotOnReason.folderInTheWay:
        final modId = _container.read(addonModsProvider)[id]?.id;
        final path = modId == null ? null : await folderInTheWay(modId);
        // Moved away meanwhile, so its switch works.
        path == null ? other() : reportFolderInTheWay(_notify, _loc, id, path);
      case AddonNotOnReason.other:
        other();
    }
  }

  /// Says that the separate No Outlines mod is still there, and offers what any delete does then.
  Future<void> _sayNotTrashed(ModInfo mod, DeleteOutcome outcome) =>
      reportModDelete(
        outcome,
        mod: mod,
        loc: _loc,
        notify: _notify,
        navigator: _navigator,
        onDeleted: () async {
          forgetDeletedMod(_container, mod.id);
          await _container.read(libraryProvider.notifier).rescan();
        },
        deleteForGood: () =>
            ApiService.deleteMod(mod.id, deleteSnapshots: false, forGood: true),
      );

  void _sayFailed(
    AddonId id,
    AddonWorkKind kind,
    AddonFailure why,
    Object? error,
  ) {
    void fail(
      String body, {
      Object? error,
      String? keycap,
      List<NotificationAction> actions = const [],
    }) => _fail(id, kind, body, error: error, keycap: keycap, actions: actions);

    switch (why) {
      case AddonFailure.page || AddonFailure.download:
        switch (error) {
          // These have nothing to do with the connection, which is all the card talks about.
          case InsufficientSpaceException(:final shortfall):
            fail(
              _loc.t(
                'marketplace.download_space_body',
                params: shortfall.params,
              ),
            );
          case DownloadWriteException():
            fail(_loc.t('addons.why.save'));
          case GbRateLimitException():
            fail(_loc.t('marketplace.error_rate_limited_hint'));
          default:
            _leaveOrSay(id, kind, const AddonNotDownloaded());
        }
      case AddonFailure.record:
        fail(_recordWhy);
      case AddonFailure.library:
        fail(
          _loc.t('addons.why.library'),
          actions: [openSettingsAction(_loc, _container)],
        );
      case AddonFailure.alreadyDownloading:
        fail(
          _loc.t('addons.why.already_downloading'),
          actions: [openDownloadsAction(_loc, _container)],
        );
      case AddonFailure.unpack:
        fail(switch (error) {
          ArchiveExtractionResult(failure: ExtractFailure.missingSevenZip) =>
            _loc.t('addons.why.no_seven_zip'),
          ArchiveExtractionResult(:final shortfall?) => _loc.t(
            'addons.why.no_space',
            params: shortfall.params,
          ),
          _ => _loc.t('addons.why.unpack'),
        });
      case AddonFailure.gameRunning:
        fail(_loc.t('addons.set.game_running'), keycap: removeCensoringKey);
      case AddonFailure.write ||
          AddonFailure.launcherOpen ||
          AddonFailure.noLauncher ||
          AddonFailure.launcherTooOld ||
          AddonFailure.otherReShade ||
          AddonFailure.checksum:
        switch (error) {
          case UpdateApplyResult():
            _sayNotWritten(id, error, error.snapshot);
          case ImportResult(:final failure?, :final shortfall):
            _show(
              importFailureMessage(
                _loc,
                failure,
                shortfall: shortfall,
                container: _container,
              ),
            );
          default:
            fail(_loc.t('addons.why.file'), error: error);
        }
    }
  }

  /// Says why a write over the addon's folder failed.
  /// When it left the folder broken, the card offers to put [saved] back.
  void _sayNotWritten(
    AddonId id,
    UpdateApplyResult result,
    ModSnapshot? saved,
  ) => _show(
    updateFailureMessage(
      _loc,
      result,
      _nameOf(id),
      _notify,
      restore: saved == null
          ? null
          : NotificationAction(
              _loc.t('mods.backups.restore'),
              () => unawaited(_mend(id, saved)),
            ),
    ),
  );

  /// Restore on the card of a write that failed halfway.
  /// Its success is said, since nothing on the page shows what is in the folder.
  Future<void> _mend(AddonId id, ModSnapshot saved) async {
    if (_busy(id)) return;
    _leave(id, null);
    switch (await mendAddon(_container, id, saved)) {
      case AddonDone():
        _notify.done(_loc.t('mods.backups.restored_title'), body: _nameOf(id));
      case AddonFailed(error: final UpdateApplyResult result):
        // Restore again means this same version, not the broken folder that was saved before this try.
        _sayNotWritten(id, result, saved);
      case final outcome:
        await _say(id, AddonWorkKind.restoring, outcome);
    }
  }

  void _show(NotificationLines lines) => _notify.show(
    lines.kind,
    lines.title,
    body: lines.body,
    actions: lines.actions,
  );

  /// A card that says that the job [kind] of [id] failed, and why.
  /// With [error] the system's own words can be copied.
  void _fail(
    AddonId id,
    AddonWorkKind kind,
    String body, {
    Object? error,
    String? keycap,
    List<NotificationAction> actions = const [],
  }) {
    final title = _loc.t(
      switch (kind) {
        AddonWorkKind.installing => 'addons.failed.installing',
        AddonWorkKind.updating => 'addons.failed.updating',
        AddonWorkKind.restoring => 'addons.failed.restoring',
        AddonWorkKind.moving => 'addons.failed.moving',
        AddonWorkKind.uninstalling => 'addons.failed.uninstalling',
        AddonWorkKind.saving ||
        AddonWorkKind.turningOn => 'addons.failed.saving',
      },
      params: {'name': _nameOf(id)},
    );
    _notify.error(
      title,
      body: body,
      keycap: keycap,
      actions: [
        ...actions,
        if (error != null)
          copyDetailsAction(_loc, _notify, title: title, body: '$error'),
      ],
    );
  }

  String get _recordWhy => _loc.t(
    'addons.why.record',
    params: {'file': p.basename(_container.read(addonStoreProvider).path)},
  );

  static String _nameOf(AddonId id) => addonTitle(id).name;
}

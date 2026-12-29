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
import '../../services/addons/reshade/reshade_jobs.dart';
import '../../services/api_service.dart';
import '../../services/archive_service.dart';
import '../../services/backup/snapshot_service.dart';
import '../../services/download/download_exceptions.dart';
import '../../services/import_result.dart';
import '../../services/log/confirmations.dart';
import '../../services/log/logger.dart';
import '../../services/mod_manager_service.dart'
    show DeleteOutcome, DeleteStatus;
import '../../services/platform_service.dart' show TrashResult;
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

/// Says that the record of the addons at [path] couldn't be read or saved.
String addonRecordWhy(AppLocalizations loc, String path) =>
    loc.t('addons.why.record', params: {'file': p.basename(path)});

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
/// For a setting it goes to [settingTroubleProvider] while the settings window is open.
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

  Future<void> install(AddonId id) => _run(
    id,
    AddonWorkKind.installing,
    () => id == AddonId.reShade
        ? installReShade(_container)
        : installAddon(_container, id),
  );

  /// Update, and Repair for a ReShade whose file is missing.
  Future<void> update(AddonId id) {
    if (id != AddonId.reShade) {
      return _run(
        id,
        AddonWorkKind.updating,
        () => updateAddon(_container, id),
      );
    }
    final repair = _container.read(reShadeProvider).value?.fileMissing ?? false;
    return _run(
      id,
      repair ? AddonWorkKind.repairing : AddonWorkKind.updating,
      () => updateReShade(_container, repair: repair),
    );
  }

  /// Turns the addon [id] on or off. A question goes over [askOver], as [pressAddonSwitch] says.
  Future<void> turn(
    AddonId id, {
    required bool on,
    required BuildContext askOver,
  }) async {
    if (id != AddonId.reShade) {
      return pressAddonSwitch(
        _container,
        _notify,
        _loc,
        id,
        turnOn: on,
        askOver: askOver,
      );
    }
    if (_busy(id)) return;
    if (await switchReShade(_container, on: on) case AddonFailed(
      :final why,
      :final error,
    )) {
      _sayFailed(
        id,
        AddonWorkKind.saving,
        why,
        error,
        title: on ? 'addons.failed.turning_on' : 'addons.failed.turning_off',
      );
    }
  }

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
    if (id == AddonId.reShade) return _uninstallReShade();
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

  Future<void> _uninstallReShade({bool forGood = false}) async {
    const id = AddonId.reShade;
    const kind = AddonWorkKind.uninstalling;
    if (_busy(id)) return;
    _leave(id, null);
    switch (await uninstallReShade(_container, forGood: forGood)) {
      case null:
        return;
      case ReShadeNotUninstalled(failed: AddonFailed(:final why, :final error)):
        _sayFailed(id, kind, why, error);
      case ReShadeUninstalled(:final outcome):
        if (outcome.deleted) return;
        final name = _nameOf(id);
        _fail(
          id,
          kind,
          outcome.status == DeleteStatus.notTrashed
              ? _loc.t('mods.delete.trash_failed_body', params: {'mod': name})
              : _loc.t('addons.why.file'),
          actions: [
            if (outcome.trash == TrashResult.unavailable)
              NotificationAction(_loc.t('mods.delete.for_good'), () async {
                if (!await askDeleteForGood(_navigator.context, name)) return;
                logConfirmation(
                  'addon.delete_for_good',
                  accepted: true,
                  subject: id.key,
                );
                await _uninstallReShade(forGood: true);
              }),
          ],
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

  /// Changes the key that opens ReShade's menu.
  Future<void> setMenuKey(String combo) async {
    const id = AddonId.reShade;
    if (_busy(id)) return;
    await _say(
      id,
      AddonWorkKind.saving,
      await setReShadeKey(_container, combo),
    );
  }

  /// Keeps ReShade's filters off the game's UI, or lets them cover it again. The settings window warns first.
  ///
  /// It shows how that goes, as for [setOutlinesGone].
  Future<void> keepFiltersOffUi({required bool on}) async {
    const id = AddonId.reShade;
    if (_busy(id)) return;
    _container.read(settingTroubleProvider.notifier).state = null;
    final outcome = await setFiltersOffUi(_container, on: on);
    await _say(id, AddonWorkKind.downloading, outcome, on: on);
    if (outcome is! AddonDone || !on || _settingsOpen(id)) return;
    _notify.done(
      _loc.t(
        'notifications.f10.on_title',
        params: {'name': _loc.t(_downloadedSetting(id))},
      ),
      body: _nameOf(id),
    );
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
    _container.read(settingTroubleProvider.notifier).state = null;
    final outcome = await setNoOutlines(_container, on);
    if (outcome is! AddonDone) {
      return _say(id, AddonWorkKind.downloading, outcome, on: on);
    }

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

  /// Report on GitHub, for a list of the game's UI that isn't supported.
  Future<void> reportUiList(AddonRefused refused) {
    const id = AddonId.reShade;
    final page = _container.read(addonPagesProvider).of(id).page;
    return reportAddon(
      _loc,
      _notify,
      id,
      version: pickAddonFile(id, page?.currentFiles)?.version ?? page?.version,
      files: refused.files,
      noOutlines: false,
      opener: urlOpener,
    );
  }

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
    _notify.error(
      _loc.t('addons.adopt.hide_failed'),
      body: addonRecordWhy(_loc, _container.read(addonStoreProvider).path),
    );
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

  /// [on] is what the job would have turned a setting to.
  Future<void> _say(
    AddonId id,
    AddonWorkKind kind,
    AddonOutcome outcome, {
    bool on = true,
  }) async {
    switch (outcome) {
      case AddonCancelled():
        return;
      case AddonUnsupported(:final files, :final noOutlines):
        _leaveOrSay(
          id,
          kind,
          AddonRefused(files, noOutlines: noOutlines),
          on: on,
        );
      case AddonDone(:final turnedOn, :final notTrashed, :final uiListKept):
        if (turnedOn case AddonNotTurnedOn(:final reason)) {
          await _sayNotOn(id, reason);
        }
        if (notTrashed case (:final mod, :final outcome)?) {
          await _sayNotTrashed(mod, outcome);
        }
        // Nobody pressed an install or a repair for its list, and the card offers a newer one then.
        if (uiListKept != null && kind == AddonWorkKind.updating) {
          await _say(id, kind, uiListKept);
        }
      case AddonFailed(:final why, :final error):
        _sayFailed(id, kind, why, error, on: on);
    }
  }

  /// Leaves [trouble] where its button is: on the addon's card, or for a setting in the settings window.
  void _leaveOrSay(
    AddonId id,
    AddonWorkKind kind,
    AddonTrouble trouble, {
    required bool on,
  }) {
    void again() => _again(id, kind, on: on);
    // A card that says what is broken goes on saying that, and a setting that is still on has no line for this.
    if (kind == AddonWorkKind.repairing || !on) {
      return _fail(
        id,
        kind,
        _loc.t('addons.install_not_downloaded'),
        actions: [retryAction(_loc, again)],
      );
    }
    if (!kind.isSetting) return _leave(id, trouble);
    if (_settingsOpen(id)) {
      _container.read(settingTroubleProvider.notifier).state = trouble;
      return;
    }
    _notify.error(
      _loc.t(
        'addons.set.still_off',
        params: {'name': _loc.t(_downloadedSetting(id))},
      ),
      body: _loc.t(switch (trouble) {
        AddonNotDownloaded() => 'addons.install_not_downloaded',
        AddonRefused() => 'addons.set.unsupported',
      }),
      actions: [
        switch (trouble) {
          AddonNotDownloaded() => retryAction(_loc, again),
          AddonRefused() => NotificationAction(
            _loc.t('addons.report'),
            () => unawaited(
              id == AddonId.reShade
                  ? reportUiList(trouble)
                  : reportNoOutlines(trouble),
            ),
          ),
        },
      ],
    );
  }

  /// Does a job again whose download failed.
  void _again(AddonId id, AddonWorkKind kind, {required bool on}) =>
      unawaited(switch (kind) {
        AddonWorkKind.installing => install(id),
        AddonWorkKind.downloading when id == AddonId.reShade =>
          keepFiltersOffUi(on: on),
        AddonWorkKind.downloading => setOutlinesGone(on: on),
        _ => update(id),
      });

  /// The name of the setting of [id] that downloads something.
  static String _downloadedSetting(AddonId id) => id == AddonId.reShade
      ? 'addons.set.filters_off_ui'
      : 'addons.set.no_outlines';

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

  /// Says why the job [kind] of [id] failed, and what to do about it. [title] is for a job that [kind] doesn't name.
  /// [on] is as [_say] has it.
  void _sayFailed(
    AddonId id,
    AddonWorkKind kind,
    AddonFailure why,
    Object? error, {
    String? title,
    bool on = true,
  }) {
    void fail(
      String body, {
      Object? error,
      String? keycap,
      List<NotificationAction> actions = const [],
    }) => _fail(
      id,
      kind,
      body,
      title: title,
      error: error,
      keycap: keycap,
      actions: actions,
    );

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
            _leaveOrSay(id, kind, const AddonNotDownloaded(), on: on);
        }
      case AddonFailure.record:
        fail(
          addonRecordWhy(
            _loc,
            id == AddonId.reShade
                ? _container.read(reShadeStoreProvider).path
                : _container.read(addonStoreProvider).path,
          ),
        );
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
      case AddonFailure.gameRunning when id == AddonId.reShade:
        fail(_loc.t('addons.set.close_game'));
      case AddonFailure.gameRunning:
        fail(_loc.t('addons.set.game_running'), keycap: removeCensoringKey);
      case AddonFailure.launcherOpen:
        fail(_loc.t('addons.why.launcher_open'), error: error);
      case AddonFailure.noLauncher:
        fail(
          [
            _loc.t('addons.why.no_launcher'),
            if (kind == AddonWorkKind.uninstalling)
              _loc.t('addons.why.no_launcher_uninstall'),
          ].join(' '),
          actions: [openSettingsAction(_loc, _container)],
        );
      case AddonFailure.launcherTooOld:
        fail(
          _loc.t(
            'addons.why.launcher_too_old',
            params: {'version': oldestReShadeLauncher},
          ),
        );
      case AddonFailure.reShadeListed:
        fail(_loc.t('addons.why.listed_reshade', params: {'found': '$error'}));
      case AddonFailure.otherReShade:
        fail(_loc.t('addons.why.other_reshade', params: {'found': '$error'}));
      case AddonFailure.fileInTheWay:
        fail(_loc.t('addons.why.file_in_the_way', params: {'found': '$error'}));
      case AddonFailure.checksum:
        fail(
          _loc.t('addons.why.checksum'),
          error: error,
          actions: [retryAction(_loc, () => _again(id, kind, on: on))],
        );
      case AddonFailure.fileGone:
        fail(
          _loc.t(
            // A switch has no download to do again, but the card's Update does.
            kind == AddonWorkKind.saving
                ? 'addons.why.file_gone_update'
                : 'addons.why.file_gone',
          ),
        );
      case AddonFailure.uiFileGone:
        fail(
          _loc.t(
            'addons.why.ui_file_gone',
            params: {'file': p.basename('$error')},
          ),
        );
      case AddonFailure.write:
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
  /// With [error] the system's own words can be copied. [title] is a key to use in place of [kind]'s.
  void _fail(
    AddonId id,
    AddonWorkKind kind,
    String body, {
    String? title,
    Object? error,
    String? keycap,
    List<NotificationAction> actions = const [],
  }) {
    final said = _loc.t(
      title ??
          switch (kind) {
            AddonWorkKind.installing => 'addons.failed.installing',
            AddonWorkKind.updating => 'addons.failed.updating',
            AddonWorkKind.repairing => 'addons.failed.repairing',
            AddonWorkKind.restoring => 'addons.failed.restoring',
            AddonWorkKind.moving => 'addons.failed.moving',
            AddonWorkKind.uninstalling => 'addons.failed.uninstalling',
            AddonWorkKind.saving ||
            AddonWorkKind.downloading => 'addons.failed.saving',
          },
      params: {'name': _nameOf(id)},
    );
    _notify.error(
      said,
      body: body,
      keycap: keycap,
      actions: [
        ...actions,
        if (error != null)
          copyDetailsAction(_loc, _notify, title: said, body: '$error'),
      ],
    );
  }

  static String _nameOf(AddonId id) => addonTitle(id).name;
}

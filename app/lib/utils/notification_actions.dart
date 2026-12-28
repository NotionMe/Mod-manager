/// The actions several kinds of card carry, built in one place so a label and what pressing it does are the same
/// wherever a card offers it.
///
/// Each takes what it needs up front, never a `BuildContext`: the card is drawn above the `Navigator` and outlives
/// the widget that raised it. An action's own failure is reported on a card of its own, since the card it was on has
/// closed by then.
library;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/constants.dart';
import '../l10n/app_localizations.dart';
import '../services/platform_service_factory.dart';
import 'notifications.dart';
import 'state_providers.dart';

/// Opens a folder in the system file manager. Production is `PlatformService.openFolderInFileManager`.
typedef NotificationFolderOpener = Future<bool> Function(String folder);

/// Shows [folder] in the file manager, and says so in an error card when it can't be opened.
Future<void> openFolderOrReport(
  AppLocalizations loc,
  NotificationCenter notify,
  String folder, {
  NotificationFolderOpener? opener,
}) async {
  final open = opener ?? PlatformServiceFactory.getInstance().openFolderInFileManager;
  var ok = false;
  try {
    ok = await open(folder);
  } catch (_) {}
  if (!ok) notify.error(loc.t('notifications.open_folder_failed_title'), body: folder);
}

/// **Open folder**: shows [folder] in the file manager. For a file, pass the folder it is in.
NotificationAction openFolderAction(
  AppLocalizations loc,
  NotificationCenter notify,
  String folder, {
  NotificationFolderOpener? opener,
}) => NotificationAction(
  loc.t('notifications.actions.open_folder'),
  () => openFolderOrReport(loc, notify, folder, opener: opener),
);

/// Shows a file in the system file manager, selected. Production is `PlatformService.showFileInFileManager`.
typedef NotificationFileShower = Future<bool> Function(String filePath);

/// Shows [filePath] selected in the file manager, and says so in an error card when its folder can't be opened.
Future<void> showFileOrReport(
  AppLocalizations loc,
  NotificationCenter notify,
  String filePath, {
  NotificationFileShower? shower,
}) => openFolderOrReport(
  loc,
  notify,
  p.dirname(filePath),
  opener: (_) => (shower ?? PlatformServiceFactory.getInstance().showFileInFileManager)(filePath),
);

/// **Show in folder**: [filePath] selected in the file manager, for a file the user asked for and will want to pick up.
NotificationAction showInFolderAction(
  AppLocalizations loc,
  NotificationCenter notify,
  String filePath, {
  NotificationFileShower? shower,
}) => NotificationAction(
  loc.t('notifications.actions.show_in_folder'),
  () => showFileOrReport(loc, notify, filePath, shower: shower),
);

/// **Copy details**: puts an error's [title] and [body] on the clipboard, for an error whose body is a raw exception
/// the user may want to paste into a bug report. The clipboard can't be seen, so a Done card says it worked.
NotificationAction copyDetailsAction(
  AppLocalizations loc,
  NotificationCenter notify, {
  required String title,
  required String body,
}) =>
    NotificationAction(loc.t('notifications.actions.copy_details'), () async {
      try {
        await Clipboard.setData(ClipboardData(text: '$title\n$body'));
      } catch (_) {
        notify.error(loc.t('notifications.copy_failed_title'), body: title);
        return;
      }
      notify.done(loc.t('notifications.copied_title'), body: title);
    });

/// Opens the guide on a mod that can't be saved in the browser, and says so in an error card when it can't be opened.
Future<void> openCantSaveGuide(AppLocalizations loc, NotificationCenter notify) =>
    openUrlOrReport(loc, notify, AppConstants.cantSaveGuideUrl);

/// Opens a link in the browser. Production is `PlatformService.openUrlInBrowser`.
typedef NotificationUrlOpener = Future<bool> Function(String url);

/// Opens [url] in the browser, and says so in an error card when it can't be opened.
Future<void> openUrlOrReport(
  AppLocalizations loc,
  NotificationCenter notify,
  String url, {
  NotificationUrlOpener? opener,
}) async {
  final open = opener ?? PlatformServiceFactory.getInstance().openUrlInBrowser;
  var ok = false;
  try {
    ok = await open(url);
  } catch (_) {}
  if (!ok) notify.error(loc.t('about.links.open_failed'), body: url);
}

/// **How to fix it**: the guide for a full drive or a mod file held open, which the user has to clear.
NotificationAction cantSaveGuideAction(AppLocalizations loc, NotificationCenter notify) =>
    NotificationAction(loc.t('notifications.actions.how_to_fix'), () => openCantSaveGuide(loc, notify));

/// **Open Settings**: for a card that tells the user to fix a setting. It opens the [section] holding it, Game &
/// folders unless told otherwise, not the field itself.
NotificationAction openSettingsAction(
  AppLocalizations loc,
  ProviderContainer container, {
  SettingsSection section = SettingsSection.folders,
}) => NotificationAction(loc.t('notifications.actions.open_settings'), () => openSettings(container, section));

/// **Open Downloads**: opens the sidebar's Downloads panel, which keeps the per-download view. [label] names it on a
/// card where the panel is where to see what the card counts, as a finished update's Show.
NotificationAction openDownloadsAction(AppLocalizations loc, ProviderContainer container, {String? label}) =>
    NotificationAction(label ?? loc.t('notifications.actions.open_downloads'), () {
      container.read(downloadsPanelRequestProvider.notifier).state++;
    });

/// **Try again**: runs [retry], for a failure where running the same thing again is safe and may well work.
NotificationAction retryAction(AppLocalizations loc, void Function() retry) =>
    NotificationAction(loc.t('notifications.actions.retry'), retry);

/// **Undo**: runs [undo], for a write that took a snapshot first, so it can be put back.
NotificationAction undoAction(AppLocalizations loc, void Function() undo) =>
    NotificationAction(loc.t('notifications.actions.undo'), undo);

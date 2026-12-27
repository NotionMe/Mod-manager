import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../l10n/app_localizations.dart';
import '../../services/api_service.dart';
import '../../services/log/logger.dart';
import '../../services/platform_service.dart';
import '../../services/platform_service_factory.dart';
import '../../utils/command_arguments.dart';
import '../../utils/game_watch.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/path_helper.dart';
import '../../utils/pick_folder.dart';
import '../../utils/state_providers.dart';

/// The settings that say what Launch game starts and how. See `docs/launch-game.md`.
enum LaunchSetting { target, arguments, runner, prefix }

/// Asks for a path for [setting]: a file for the launcher and the runner, a folder for the prefix. Null when the
/// picker was cancelled. Production is [pickLaunchPath].
typedef LaunchPathPicker = Future<String?> Function(BuildContext context, LaunchSetting setting);

/// Saves [value] for [setting], where null goes back to the default. Production is [writeLaunchSetting]; a test
/// passes its own so nothing reaches the real `config.json`.
typedef LaunchSettingWriter = Future<void> Function(LaunchSetting setting, String? value);

Future<String?> pickLaunchPath(BuildContext context, LaunchSetting setting) async {
  final loc = context.loc;
  switch (setting) {
    case LaunchSetting.prefix:
      return pickFolderPath(loc.t('settings.launch.prefix_choose'));
    case LaunchSetting.target:
    case LaunchSetting.runner:
      final title = setting == LaunchSetting.target ? 'shell.launch.choose' : 'settings.launch.runner_choose';
      final picked = await FilePicker.pickFile(dialogTitle: loc.t(title));
      return picked?.path;
    case LaunchSetting.arguments:
      return null;
  }
}

Future<void> writeLaunchSetting(LaunchSetting setting, String? value) => switch (setting) {
  LaunchSetting.target => ApiService.setLaunchTarget(value ?? ''),
  LaunchSetting.arguments => ApiService.setLaunchArguments(value),
  LaunchSetting.runner => ApiService.setWineRunner(value ?? ''),
  LaunchSetting.prefix => ApiService.setWinePrefix(value ?? ''),
};

/// Starts the game through the XXMI Launcher beside ZZMI, or the file chosen instead, asking for one when there is
/// neither.
///
/// A launch that works is its own feedback, the game opening, so only a failure is reported, including one the
/// game's anti-cheat will cause when names can't be looked up inside umu-run's container.
///
/// Only while the game is closed ([gameStateProvider]), from either door: a call while it starts or runs does nothing.
/// From the start on, [GameWatch] follows the game.
Future<void> launchGame(
  BuildContext context,
  WidgetRef ref, {
  PlatformService? platform,
  LaunchPathPicker? picker,
  LaunchSettingWriter? writer,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(gameStateProvider) != GameState.closed) return;
  var target = ref.read(launchTargetProvider);
  // Looked for again on every press, so a launcher installed since the last look is found.
  if (target.isEmpty) target = await ref.refresh(xxmiLauncherProvider.future) ?? '';
  if (!context.mounted) return;
  if (target.isEmpty) {
    final chosen = await (picker ?? pickLaunchPath)(context, LaunchSetting.target);
    if (chosen == null || !context.mounted) return;
    await (writer ?? writeLaunchSetting)(LaunchSetting.target, chosen);
    target = chosen;
  }

  final request = LaunchRequest(
    executable: target,
    arguments: ref.read(launchArgumentsProvider),
    runner: ref.read(wineRunnerProvider),
    prefix: ref.read(winePrefixProvider),
    useUmu: ref.read(wineUseUmuProvider),
    // The switch for the app's own log file covers this one too.
    logFile: Log.writesToFile ? PathHelper.getLaunchLogPath() : null,
  );
  final service = platform ?? PlatformServiceFactory.getInstance();
  // Asked again, since the game may have started while the question for a launcher was open.
  if (container.read(gameStateProvider) != GameState.closed) return;
  final starting = container.read(launchStartingProvider.notifier);
  starting.state = true;
  final LaunchResult result;
  try {
    result = await service.launchGame(request);
    if (result.outcome == LaunchOutcome.started) container.read(gameWatchProvider.notifier).launched(request, result);
  } finally {
    starting.state = false;
  }
  if (!context.mounted) return;

  final loc = context.loc;
  final file = p.basename(target);
  // Every outcome but a failed start is fixed by a setting in Settings' Launching section.
  final settings = [openSettingsAction(loc, container, section: SettingsSection.launching)];
  switch (result.outcome) {
    case LaunchOutcome.started:
      // Not waited for: the check can take 20 seconds, and the button ignores a press until this returns.
      unawaited(_warnWithoutDns(result, context.notify, loc, settings));
    case LaunchOutcome.notFound:
      context.notify.error(loc.t('shell.launch.not_found_title'), body: target, actions: settings);
    case LaunchOutcome.unsupported:
      context.notify.error(
        loc.t('shell.launch.unsupported_title'),
        body: loc.t('shell.launch.unsupported_body', params: {'file': file}),
        actions: settings,
      );
    case LaunchOutcome.runnerMissing:
      context.notify.error(
        loc.t('shell.launch.runner_missing_title'),
        body: result.program ?? request.runner,
        actions: settings,
      );
    case LaunchOutcome.prefixRequired:
      context.notify.error(
        loc.t('shell.launch.prefix_required_title'),
        body: loc.t('shell.launch.prefix_required_body'),
        actions: settings,
      );
    case LaunchOutcome.failed:
      context.notify.error(loc.t('shell.launch.failed_title'), body: file);
  }
}

/// Warns when names can't be looked up inside umu-run's container. The warning stays until closed, since the user is
/// looking at the game when it arrives.
Future<void> _warnWithoutDns(
  LaunchResult result,
  NotificationCenter notify,
  AppLocalizations loc,
  List<NotificationAction> actions,
) async {
  if (await result.containerDns != false) return;
  notify.warning(
    loc.t('shell.launch.container_dns_title'),
    body: loc.t('shell.launch.container_dns_body'),
    stays: true,
    actions: actions,
  );
}

/// Says that the game of a launch closed at once or never came, with the launch log when there is one.
///
/// Says nothing when the user is told or knows why: names that can't be looked up in umu-run's container have their
/// own warning, and without `--nogui` it is the user who closes the launcher's window.
Future<void> reportEndedLaunch(BuildContext context, EndedLaunch ended) async {
  final loc = context.loc;
  final notify = context.notify;
  if (ended.end == LaunchEnd.neverOpened && !splitCommandArguments(ended.request.arguments).contains('--nogui')) return;
  if (await ended.result.containerDns == false) return;
  final log = ended.request.logFile;
  final hasLog = log != null && File(log).existsSync();
  notify.error(
    loc.t(switch (ended.end) {
      LaunchEnd.closedEarly => 'shell.launch.closed_early_title',
      LaunchEnd.neverOpened => 'shell.launch.never_opened_title',
    }),
    body: loc.t(hasLog ? 'shell.launch.see_log' : 'shell.launch.game'),
    actions: [
      if (hasLog)
        NotificationAction(loc.t('shell.launch.open_log'), () => openFolderOrReport(loc, notify, log)),
    ],
  );
}

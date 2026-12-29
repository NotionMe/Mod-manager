import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../l10n/app_localizations.dart';
import '../../services/app_update_service.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';

/// Asks GitHub for a newer version of the app once, when the main screen first shows, unless the user switched that off.
///
/// Only a newer version gets a card. A check that failed or found nothing shows in About alone, since nobody asked for
/// it (`docs/app-updates.md`). Draws nothing.
class AppUpdateLaunchCheck extends ConsumerStatefulWidget {
  const AppUpdateLaunchCheck({super.key, this.urlOpener});

  /// Opens the download page. Injected only by tests.
  final NotificationUrlOpener? urlOpener;

  @override
  ConsumerState<AppUpdateLaunchCheck> createState() => _AppUpdateLaunchCheckState();
}

class _AppUpdateLaunchCheckState extends ConsumerState<AppUpdateLaunchCheck> {
  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    final answer = ref.read(appUpdateResultProvider.notifier);
    if (!ref.read(appUpdateCheckOnLaunchProvider) || answer.state != null) return;
    final result = await ref.read(appUpdateServiceProvider).check();
    // The user can press Check for updates meanwhile, and has seen that answer.
    if (!mounted || answer.state != null) return;
    answer.state = result;
    if (result.outcome != AppUpdateOutcome.newer) return;

    final loc = context.loc;
    final notify = context.notify;
    notify.updateAvailable(
      loc.t('about.new_version_title', params: {'version': result.latest ?? ''}),
      body: loc.t('about.new_version_body', params: {'version': AppConstants.appVersion}),
      actions: [
        NotificationAction(
          loc.t('about.download_page'),
          () => openUrlOrReport(loc, notify, result.downloadPage, opener: widget.urlOpener),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

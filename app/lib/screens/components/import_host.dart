import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../l10n/app_localizations.dart';
import '../../services/log/logger.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../dialogs/import_drop_flow.dart';

final Logger _log = Logger('mods');

/// Runs what the Library's drop, paste and Add mod put in [importQueueProvider], one import at a time.
///
/// **Mounted above the page switcher**, like `DownloadQueueHost`: a page is disposed when the user goes to another, and an import owned by it would end there.
/// Below the `Navigator`, since an import asks its questions in dialogs, over whatever page is on screen.
class ImportHost extends ConsumerStatefulWidget {
  const ImportHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ImportHost> createState() => _ImportHostState();
}

class _ImportHostState extends ConsumerState<ImportHost> {
  bool _running = false;

  @override
  Widget build(BuildContext context) {
    ref.listen<List<ImportRequest>>(importQueueProvider, (previous, queue) {
      if (previous != null && previous.isNotEmpty && queue.length > previous.length) {
        final loc = context.loc;
        context.notify.note(
          loc.t('mods.import_working.queued'),
          body: subjectList(loc, [for (final dropped in queue.last.paths) path.basename(dropped)]),
        );
      }
      unawaited(_run());
    });
    return widget.child;
  }

  Future<void> _run() async {
    if (_running) return;
    _running = true;
    final queue = ref.read(importQueueProvider.notifier);
    while (mounted && ref.read(importQueueProvider).isNotEmpty) {
      try {
        await importDropped(context, ref, ref.read(importQueueProvider).first);
      } catch (error, stack) {
        _log.error('import ended with an error', error: error, stack: stack);
      }
      queue.finishRunning();
    }
    _running = false;
  }
}

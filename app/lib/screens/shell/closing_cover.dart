import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/button_working.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/state_providers.dart';
import '../components/zenith_dialog.dart';

/// Covers the pages, dialogs and notifications while closing waits for a write ([appClosingProvider]), since a write asked for by then never starts and its button would hang.
///
/// The cover takes every press and key at once; what it says shows only after [showAfter], so a short wait closes without a flash.
class ClosingCover extends ConsumerStatefulWidget {
  const ClosingCover({super.key, required this.child});

  static const Duration showAfter = Duration(milliseconds: 500);

  final Widget child;

  @override
  ConsumerState<ClosingCover> createState() => _ClosingCoverState();
}

class _ClosingCoverState extends ConsumerState<ClosingCover> {
  Timer? _delay;
  bool _shown = false;

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(appClosingProvider, (_, closing) {
      _delay?.cancel();
      _delay = closing ? Timer(ClosingCover.showAfter, () => setState(() => _shown = true)) : null;
      if (!closing) setState(() => _shown = false);
    });
    final closing = ref.watch(appClosingProvider);
    final loc = context.loc;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(excluding: closing, child: widget.child),
        if (closing)
          BlockSemantics(
            child: ModalBarrier(
              dismissible: false,
              color: _shown ? Theme.of(context).colorScheme.scrim : null,
            ),
          ),
        if (_shown)
          ZenithDialog.compact(
            title: loc.t('app.closing_title'),
            width: 400,
            alert: true,
            leading: const ZenithSpinner(size: 20),
            body: Text(loc.t('app.closing_body'), style: Theme.of(context).textTheme.bodyMedium),
            actions: const [],
          ),
      ],
    );
  }
}

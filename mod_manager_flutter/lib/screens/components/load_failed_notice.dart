import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';

/// Why something a page shows couldn't be read, with Try again: the Library's load error and the Loadouts page's unreadable file.
/// It sizes to its content, so the caller places it.
class LoadFailedNotice extends StatelessWidget {
  const LoadFailedNotice({super.key, required this.title, required this.message, required this.onRetry});

  final String title;

  /// What went wrong, centred under [title]; a span, so a part such as a path can take its own style.
  final InlineSpan message;

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        Text(title, style: text.titleMedium?.copyWith(color: palette.text)),
        Text.rich(message, textAlign: TextAlign.center, style: text.bodySmall?.copyWith(color: palette.text3)),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded),
          label: Text(context.loc.t('mods.errors.retry')),
        ),
      ],
    );
  }
}

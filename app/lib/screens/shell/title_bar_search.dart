import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/state_providers.dart';
import 'keycap.dart';

/// The search field's width in a title bar [barWidth] wide: 440, or 40% of the bar less its 16px left inset when
/// that is narrower.
double titleBarSearchWidth(double barWidth) => math.min(440, 0.4 * (barWidth - 16));

/// The title bar's search field, which opens and closes the command palette (`docs/command-palette.md` §1).
///
/// A pointer target only: it takes no keyboard focus, as the window buttons beside it take none, and the keyboard
/// has Ctrl K. It raises [commandPaletteRequestProvider]; the palette's host decides whether the palette opens.
class TitleBarSearchField extends ConsumerStatefulWidget {
  const TitleBarSearchField({super.key});

  static const double height = 30;

  @override
  ConsumerState<TitleBarSearchField> createState() => _TitleBarSearchFieldState();
}

class _TitleBarSearchFieldState extends ConsumerState<TitleBarSearchField> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final label = context.loc.t('shell.search.placeholder');
    final foreground = _hovered ? palette.text : palette.text3;
    void open() => ref.read(commandPaletteRequestProvider.notifier).state++;

    // Its own tap action: excluding the children's semantics drops the detector's.
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: open,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: open,
          child: Container(
            height: TitleBarSearchField.height,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: palette.field,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: palette.fieldBorder),
            ),
            child: Row(
              spacing: 8,
              children: [
                Icon(Icons.search_rounded, size: 16, color: foreground),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(color: foreground),
                  ),
                ),
                const Keycap('Ctrl K'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

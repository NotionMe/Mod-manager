import 'package:material_ui/material_ui.dart';

import '../../../core/palette.dart';
import '../../../services/palette_search.dart';
import 'command_palette.dart';

/// What Enter or a click picked in the command palette, for its host to run once the palette has closed. The route
/// closes with null for Escape, the scrim and Ctrl K.
sealed class PaletteChoice {
  const PaletteChoice();
}

/// A row of the results.
final class PaletteEntryChoice extends PaletteChoice {
  const PaletteEntryChoice(this.entry);

  final PaletteEntry entry;
}

/// "Search GameBanana for …", the one row offered when nothing matched.
final class PaletteSearchChoice extends PaletteChoice {
  const PaletteSearchChoice(this.text);

  final String text;
}

/// The command palette as a route on the root navigator, as the Downloads panel is: under the title bar, over a scrim
/// that covers the sidebar and the page, opening and closing at once.
class CommandPaletteRoute extends RawDialogRoute<PaletteChoice?> {
  CommandPaletteRoute(BuildContext context)
    : super(
        pageBuilder: (context, _, _) => const _PaletteFrame(),
        barrierDismissible: true,
        barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
        barrierColor: ZenithPalette.of(context).downloadsScrim,
        transitionDuration: Duration.zero,
        transitionBuilder: (context, animation, secondary, child) => child,
      );
}

/// The dialog's box: top-centred 66px under the navigator, which starts under the 44px title bar, so it stands 110px
/// from the window's top as the board draws it; 16px clear of the sides and the bottom.
class _PaletteFrame extends StatelessWidget {
  const _PaletteFrame();

  static const double maxWidth = 640;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 66, 16, 16),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: maxWidth),
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: palette.commandSurface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: palette.fieldBorder),
              boxShadow: [BoxShadow(color: palette.commandShadow, offset: const Offset(0, 30), blurRadius: 80)],
            ),
            child: const Material(type: MaterialType.transparency, child: CommandPalette()),
          ),
        ),
      ),
    );
  }
}

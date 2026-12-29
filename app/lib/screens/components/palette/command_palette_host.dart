import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../services/palette_search.dart';
import '../../../utils/addon_providers.dart';
import '../../../utils/marketplace_providers.dart';
import '../../../utils/state_providers.dart';
import 'command_palette_route.dart';
import 'palette_actions.dart';
import 'palette_rows.dart' show PalettePanel;

/// Opens the command palette on Ctrl K or a raise of [commandPaletteRequestProvider], and runs what it picked once it
/// has closed (`docs/command-palette.md` §1, §5).
///
/// Mounted on the main screen inside `LibraryActionsHost`, so a result runs from here under the page: a dialog it
/// opens lands on the page, and the update list and the launch's pickers reach the host above. The only owner of
/// Ctrl K: the palette's own field binds nothing to it.
class CommandPaletteHost extends ConsumerStatefulWidget {
  const CommandPaletteHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<CommandPaletteHost> createState() => _CommandPaletteHostState();
}

class _CommandPaletteHostState extends ConsumerState<CommandPaletteHost> {
  CommandPaletteRoute? _route;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  /// Ctrl K, matched by its logical key, with no other modifier. A repeat does nothing. True only when it acted.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.keyK) return false;
    final keyboard = HardwareKeyboard.instance;
    if (!keyboard.isControlPressed || keyboard.isShiftPressed || keyboard.isAltPressed || keyboard.isMetaPressed) {
      return false;
    }
    return _toggle();
  }

  /// Closes the palette when it is the top route, or opens it over the page when nothing else is over the page: not
  /// over a dialog, the right-click menu, a popover or the Downloads panel, and not while a popup the palette opened
  /// is over it.
  bool _toggle() {
    if (!mounted || ref.read(appClosingProvider)) return false;
    if (_route case final route?) {
      if (!route.isCurrent) return false;
      route.navigator?.pop();
      return true;
    }
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return false;
    unawaited(_open());
    return true;
  }

  Future<void> _open() async {
    final route = CommandPaletteRoute(context);
    _route = route;
    final choice = await Navigator.of(context, rootNavigator: true).push(route);
    if (identical(_route, route)) _route = null;
    if (choice == null || !mounted) return;
    _run(choice);
  }

  void _run(PaletteChoice choice) {
    final container = ProviderScope.containerOf(context, listen: false);
    switch (choice) {
      case PaletteSearchChoice(:final text):
        setMarketplaceSearch(container, text);
        ref.read(marketplaceRoutesProvider.notifier).toGrid();
        ref.read(destinationProvider.notifier).state = AppDestination.browse;
      case PaletteEntryChoice(:final entry):
        switch (entry) {
          case CharacterEntry(:final groupId):
            // The user's own pick, as a click on the row is, so a drop then files under this character.
            ref.read(selectedCharacterIdProvider.notifier).state = groupId;
            ref.read(characterPickedByUserProvider.notifier).state = true;
            ref.read(openModPageProvider.notifier).state = null;
            ref.read(destinationProvider.notifier).state = AppDestination.characters;
          case ModEntry(:final modId):
            final mod = ref.read(modsProvider).where((m) => m.id == modId).firstOrNull;
            if (mod != null) showModPage(container, mod);
          case AddonEntry(:final id):
            openAddon(container, id);
          case TagEntry(:final tag):
            openAllModsFiltered(ref, AllModsFilter.all, tag: tag);
          case PageEntry(:final page):
            switch (page) {
              case final AppDestination view when isLibraryView(view):
                goToLibraryView(container, view);
              case AppDestination.settings:
                openSettings(container);
              case final AppDestination destination:
                ref.read(destinationProvider.notifier).state = destination;
              case final SettingsSection section:
                openSettings(container, section);
              case PalettePanel.downloads:
                ref.read(downloadsPanelRequestProvider.notifier).state++;
            }
          case final ActionEntry action:
            unawaited(runPaletteAction(context, ref, action));
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(commandPaletteRequestProvider, (_, _) => _toggle());
    return widget.child;
  }
}

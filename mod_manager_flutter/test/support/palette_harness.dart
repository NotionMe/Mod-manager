import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/screens/components/library_actions_host.dart';
import 'package:mod_manager_flutter/screens/components/palette/command_palette.dart';
import 'package:mod_manager_flutter/screens/components/palette/command_palette_host.dart';
import 'package:mod_manager_flutter/services/bulk_update_check.dart';
import 'package:mod_manager_flutter/services/origin_write.dart';

import 'all_mods_harness.dart';
import 'library_override.dart';
import 'localized_harness.dart';
import 'test_container.dart';

/// The text a page under the palette shows, so a test can tell the page is there.
const palettePageText = 'the page';

/// Mounts a plain page under a [CommandPaletteHost], inside a [LibraryActionsHost] whose fetchers throw unless
/// [updateFetcher] is given, over [mods] held in memory, and hands back its container. Pass a `TempLibrary`'s
/// overrides in [overrides] for a test whose results write. [page] replaces the plain page, such as one with a
/// button that opens a dialog.
Future<ProviderContainer> pumpPaletteHost(
  WidgetTester tester,
  List<ModInfo> mods, {
  List<Override> overrides = const [],
  Locale locale = const Locale('en'),
  Size surfaceSize = const Size(1440, 856),
  Brightness brightness = Brightness.dark,
  ModRecordFetcher? updateFetcher,
  Widget? page,
}) async {
  final container = testContainer(overrides: [libraryOf(mods), ...overrides]);
  addTearDown(container.dispose);
  await loadTableFonts(tester);
  await pumpLocalized(
    tester,
    LibraryActionsHost(
      updateFetcher: updateFetcher ?? (_) async => throw StateError('no fetch expected'),
      updatesFetcher: (_) async => throw StateError('no fetch expected'),
      originWriter: (_, _) async => OriginWriteResult.writeFailed,
      child: CommandPaletteHost(child: page ?? const Center(child: Text(palettePageText))),
    ),
    locale: locale,
    container: container,
    surfaceSize: surfaceSize,
    brightness: brightness,
  );
  expectBuilt(CommandPaletteHost);
  return container;
}

/// Presses Ctrl K and answers whether something took it.
Future<bool> pressCtrlK(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  final handled = await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
  return handled;
}

/// Opens the palette with Ctrl K and checks it is built.
Future<void> openPalette(WidgetTester tester) async {
  await pressCtrlK(tester);
  expectBuilt(CommandPalette);
}

/// Types [query] into the palette's field, replacing what is there.
Future<void> typeInPalette(WidgetTester tester, String query) async {
  await tester.enterText(find.descendant(of: find.byType(CommandPalette), matching: find.byType(TextField)), query);
  await tester.pumpAndSettle();
}

/// Presses [key] in the palette and answers whether it was handled.
Future<bool> pressInPalette(WidgetTester tester, LogicalKeyboardKey key) async {
  final handled = await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
  return handled;
}

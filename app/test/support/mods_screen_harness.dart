import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/screens/components/import_host.dart';
import 'package:zenith/screens/components/library_actions_host.dart';
import 'package:zenith/screens/mods_screen.dart';
import 'package:zenith/services/origin_write.dart';
import 'package:zenith/utils/state_providers.dart';

import 'library_override.dart';
import 'localized_harness.dart';
import 'temp_library.dart';
import 'test_container.dart';

/// Mounts the Library page the way `main.dart` does, under an [ImportHost] and a [LibraryActionsHost], and hands back its container.
///
/// [selected] is the character list's row, set as the app would before any click: [characterPickedByUserProvider]
/// stays false.
///
/// The list on screen is [mods], held in memory ([libraryOf]); a rescan leaves it as it is. [temp] is where every
/// write lands: `ApiService` points at it, so a toggle, a favourite or a note reaches a real folder and a real
/// `config.json` that are not the developer's. The backups listing is empty rather than read from `<appData>`.
///
/// Nothing reaches the network: both update fetchers throw if called.
Future<ProviderContainer> pumpModsScreen(
  WidgetTester tester,
  TempLibrary temp,
  List<ModInfo> mods, {
  String? selected,
  Override? library,
  Size surfaceSize = const Size(1200, 800),

  /// The library service the screen's flows reach, in place of [temp]'s own: a `RecordingService`'s overrides.
  List<Override>? services,

  /// Anything else the test puts in place, such as the download queue or the GameBanana client.
  List<Override> overrides = const [],

  /// What stands under the hosts: the Library page, or a switcher that starts on it.
  Widget page = const ModsScreen(),
}) async {
  final container = testContainer(
    overrides: [
      library ?? libraryOf(mods),
      ...services ?? temp.overrides,
      modBackupsProvider.overrideWith((ref) async => <String>{}),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  container.read(selectedCharacterIdProvider.notifier).state = selected;

  await pumpLocalized(
    tester,
    ImportHost(
      child: LibraryActionsHost(
        updateFetcher: (_) async => throw StateError('no fetch expected'),
        updatesFetcher: (_) async => throw StateError('no fetch expected'),
        originWriter: (_, _) async => OriginWriteResult.writeFailed,
        child: page,
      ),
    ),
    container: container,
    surfaceSize: surfaceSize,
  );
  expectBuilt(ModsScreen);
  return container;
}

/// The character page's one scroll view, which holds the header, the filter row and the grid.
Finder pageScrollable() =>
    find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first;

/// The character page's scroll position.
ScrollPosition pagePosition(WidgetTester tester) => tester.state<ScrollableState>(pageScrollable()).position;

/// The card of the mod with folder id [id], as the grid keys it.
Finder cardOf(String id) => find.byKey(ValueKey('mod_$id'));

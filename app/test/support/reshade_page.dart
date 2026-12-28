import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenith/screens/addons/addons_screen.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/state_providers.dart';

import 'addons_page_rig.dart';
import 'all_mods_harness.dart' show loadDisplayFont, loadTableFonts;
import 'localized_harness.dart';
import 'reshade_rig.dart';

/// The pages of the five mods, as if they were read a moment ago: ReShade needs none of them.
class _CheckedPages extends AddonPagesNotifier {
  @override
  AddonPages build() => AddonPages(checkedAt: DateTime.now());
}

/// [ReShadeRig.container] for the Addons page.
ProviderContainer reShadePageContainer(
  ReShadeRig rig, [
  List<Override> overrides = const [],
]) {
  final container = rig.container([
    addonPagesProvider.overrideWith(_CheckedPages.new),
    ...overrides,
  ]);
  container.read(modsPathProvider.notifier).state = rig.library.mods.path;
  return container;
}

/// Reads what the page needs from the disk.
Future<void> readReShadePage(
  WidgetTester tester,
  ProviderContainer container,
) => tester.runAsync(() async {
  await container.read(libraryProvider.future);
  await container.read(addonsProvider.future);
  try {
    await container.read(reShadeProvider.future);
  } on ReShadeUnreadable {
    // The card says it.
  }
});

/// Waits until the disk is read. A read left halfway keeps the store of `reshade.json` busy for the next one.
Future<void> reShadeIsRead(WidgetTester tester, ProviderContainer container) =>
    until(
      tester,
      () => !container.read(reShadeProvider).isLoading,
      'the disk is read',
    );

/// Shows the Addons page, which adds the links it opens to [opened].
Future<void> pumpReShadePage(
  WidgetTester tester,
  ProviderContainer container, {
  required List<String> opened,
  Locale locale = const Locale('en'),
}) async {
  await loadTableFonts(tester);
  await loadDisplayFont(tester);
  await readReShadePage(tester, container);
  await pumpLocalized(
    tester,
    AddonsScreen(
      urlOpener: (url) async {
        opened.add(url);
        return true;
      },
    ),
    container: container,
    locale: locale,
    settle: false,
  );
  expectBuilt(AddonsScreen);
  await reShadeIsRead(tester, container);
  await settleIo(tester);
}

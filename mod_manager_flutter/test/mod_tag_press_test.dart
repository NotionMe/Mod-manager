import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/screens/components/mod_tags.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/localized_harness.dart';
import 'support/test_container.dart';

/// Pressing a mod's tag opens All mods narrowed to that tag, whatever the table was showing before.
void main() {
  testWidgets('a pressed tag opens All mods on it alone', (tester) async {
    final container = testContainer();
    addTearDown(container.dispose);
    container.read(openModPageProvider.notifier).state = const ModPageRequest('Ellen Maid');
    container.read(allModsSearchProvider.notifier).state = 'miyabi';
    container.read(allModsFilterProvider.notifier).state = AllModsFilter.favorites;
    await pumpLocalized(tester, const Scaffold(body: ModTags(['Maid', 'Swimsuit'])), container: container);

    await tester.tap(find.text('Swimsuit'));
    await tester.pump();

    expect(container.read(destinationProvider), AppDestination.allMods);
    expect(container.read(allModsTagProvider), 'Swimsuit');
    expect(container.read(allModsFilterProvider), AllModsFilter.all);
    expect(container.read(allModsSearchProvider), isEmpty);
    expect(container.read(openModPageProvider), isNull, reason: "the mod's page would cover the table");
  });
}

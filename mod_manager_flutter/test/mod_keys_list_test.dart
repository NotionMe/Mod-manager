import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/screens/components/mod_detail_parts.dart';
import 'package:mod_manager_flutter/screens/shell/keycap.dart';

import 'support/localized_harness.dart';

/// The keys a mod binds, in the details panel and on its Keys tab.
void main() {
  Future<void> pumpKeys(WidgetTester tester, List<(String, String)> keys) => pumpLocalized(
    tester,
    Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: 300, child: ModKeysList(keys: keys)),
    ),
    surfaceSize: const Size(600, 600),
  );

  testWidgets('a long combination wraps inside its row, and leaves the name room', (tester) async {
    await pumpKeys(tester, [('Swimsuit', 'CTRL ALT SHIFT VK_LEFT VK_NUMPAD5 XB_DPAD_DOWN'), ('Hat', 'VK_F6')]);

    expect(tester.takeException(), isNull);
    final list = tester.getRect(find.byType(ModKeysList));
    final caps = find.byType(Keycap);
    expect(caps, findsNWidgets(7));
    for (var i = 0; i < 7; i++) {
      expect(tester.getRect(caps.at(i)).right, lessThanOrEqualTo(list.right - 12));
    }
    expect(tester.getTopLeft(caps.at(5)).dy, greaterThan(tester.getTopLeft(caps.at(0)).dy));
    expect(tester.getSize(find.text('Swimsuit')).width, greaterThan(80));
  });

  testWidgets('a short one ends at the right edge', (tester) async {
    await pumpKeys(tester, [('Hat', 'CTRL VK_F6')]);
    expect(tester.getRect(find.byType(Keycap).last).right, tester.getRect(find.byType(ModKeysList)).right - 13);
  });
}

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mod_manager_flutter/screens/shell/app_frame.dart';
import 'package:mod_manager_flutter/utils/markdown_description.dart';

import 'support/localized_harness.dart';

/// The markdown package draws the menu on a description's text itself, with `material_ui`'s widgets only while it finds
/// their theme and texts. Otherwise it falls back to the ones inside Flutter, which have neither.
void main() {
  for (final brightness in Brightness.values) {
    testWidgets("the menu on a description's text is ${brightness.name} and translated", (tester) async {
      await pumpLocalized(
        tester,
        Builder(builder: (context) => buildDescriptionMarkdown(context, 'Some words to copy', onLaunchUrl: (_) {})),
        locale: const Locale('uk'),
        brightness: brightness,
        builder: (context, child) => AppFrame(search: false, child: child!),
      );
      final text = find.textContaining('Some words', findRichText: true).last;
      final app = Theme.of(tester.element(text));

      await tester.tapAt(
        tester.getTopLeft(text) + const Offset(20, 8),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();

      final selectAll = find.text('Вибрати всі');
      expect(selectAll, findsOneWidget);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget, reason: "material_ui's, not Flutter's");
      final menu = Theme.of(tester.element(selectAll));
      expect(menu.colorScheme.brightness, brightness);
      expect(menu.colorScheme.primary, app.colorScheme.primary);
      expect(menu.cardColor, app.cardColor);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }
}

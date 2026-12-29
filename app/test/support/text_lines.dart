import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// How many lines the text [title] is drawn on. Load the app's fonts first: the test font breaks lines elsewhere.
int linesOf(WidgetTester tester, String title) {
  final text = tester.renderObject<RenderParagraph>(find.text(title));
  final boxes = text.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: title.length));
  return {for (final box in boxes) box.top}.length;
}

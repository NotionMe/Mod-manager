import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/screens/components/progress_track.dart';

import 'support/localized_harness.dart';

void main() {
  /// Where the sweep's segment starts in the bar.
  double segmentLeft(WidgetTester t) {
    final segment = find.descendant(of: find.byType(ProgressTrack), matching: find.byType(DecoratedBox));
    return t.getTopLeft(segment).dx - t.getTopLeft(find.byType(ProgressTrack)).dx;
  }

  Future<void> pumpSweep(WidgetTester t, {bool settle = false}) async {
    await pumpLocalized(
      t,
      const Center(child: SizedBox(width: 100, child: ProgressTrack(value: null, height: 6))),
      settle: settle,
    );
    expectBuilt(ProgressTrack);
  }

  testWidgets('a sweep crosses the bar', (t) async {
    await pumpSweep(t);
    expect(segmentLeft(t), closeTo(-35, 0.01));
    await t.pump(const Duration(milliseconds: 700));
    expect(segmentLeft(t), closeTo(32.5, 0.01));
  });

  testWidgets('a sweep stands still in view under reduced motion', (t) async {
    t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    // Nothing repeats, so the bar settles.
    await pumpSweep(t, settle: true);
    expect(segmentLeft(t), closeTo(30, 0.01));
  });
}

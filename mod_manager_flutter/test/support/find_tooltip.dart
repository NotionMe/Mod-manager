import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A tooltip kept from screen readers, by its [message]. `find.byTooltip` finds such a one only when it is the `Tooltip`
/// inside Flutter itself, not `material_ui`'s.
Finder findUnspokenTooltip(String message) =>
    find.byWidgetPredicate((w) => w is Tooltip && (w.excludeFromSemantics ?? false) && w.message == message);

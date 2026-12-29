import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/l10n/app_localizations.dart';
import 'package:zenith/utils/byte_format.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the time left is in the language of the app', () async {
    final en = AppLocalizations(const Locale('en'));
    final uk = AppLocalizations(const Locale('uk'));
    await Future.wait([en.load(), uk.load()]);

    const times = [Duration(hours: 1, minutes: 5), Duration(minutes: 8, seconds: 20), Duration(seconds: 40)];
    expect([for (final time in times) formatDuration(en, time)], ['1h 5m', '8m', '40s']);
    expect([for (final time in times) formatDuration(uk, time)], ['1 год 5 хв', '8 хв', '40 с']);
  });
}

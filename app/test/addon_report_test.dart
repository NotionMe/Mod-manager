import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/constants.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/services/addons/addon_report.dart';

/// The issue that Report on GitHub opens, for an addon version that Zenith doesn't know.
void main() {
  Uri report({
    String? version = '7.11',
    List<String> files = const ['v711/RabbitFX.ini', 'v711/New folder'],
  }) => addonReportUrl(AddonId.rabbitFx, version: version, files: files);

  test('opens a new issue in Zenith\'s own repository', () {
    expect(
      '${report()}',
      startsWith('https://github.com/RalkeyOfficial/zenith/issues/new?'),
    );
  });

  test('names the addon, its version, its files and Zenith\'s version', () {
    final Uri(:queryParameters) = report();
    expect(queryParameters.keys, {'title', 'body'});
    expect(queryParameters['title'], contains('RabbitFX 7.11'));
    final body = queryParameters['body']!;
    for (final part in [
      'RabbitFX',
      '7.11',
      'v711/RabbitFX.ini',
      'v711/New folder',
      AppConstants.appVersion,
    ]) {
      expect(body, contains(part));
    }
  });

  test('says so when the page gives no version', () {
    final Uri(:queryParameters) = report(version: null);
    expect(queryParameters['title'], isNot(contains('null')));
    expect(queryParameters['body'], contains('Version: unknown'));
  });

  test('names No Outlines when only that file is refused', () {
    final Uri(:queryParameters) = addonReportUrl(
      AddonId.censorRemover,
      version: null,
      files: const ['no_outlines/New.ini'],
      noOutlines: true,
    );
    expect(queryParameters['title'], contains('No Outlines'));
    expect(queryParameters['title'], contains('Censor Remover'));
    expect(queryParameters['body'], contains('Addon: Censor Remover'));
    expect(queryParameters['body'], contains('File: No Outlines'));
    expect(queryParameters['body'], contains('no_outlines/New.ini'));
  });

  test("names the UI list for ReShade, whose own version is Zenith's", () {
    final Uri(:queryParameters) = addonReportUrl(
      AddonId.reShade,
      version: 'v1.2',
      files: const ['uifix12.rar'],
    );
    expect(queryParameters['title'], "ReShade UI list v1.2 isn't supported");
    final body = queryParameters['body']!;
    for (final line in [
      'Addon: ReShade',
      'File: UI list',
      'Version: v1.2',
      '- uifix12.rar',
    ]) {
      expect(body.split('\n'), contains(line));
    }
  });

  test('stays short enough for a link with a long list of files', () {
    final url = report(
      files: [for (var i = 0; i < 400; i++) '${'long name ' * 20}$i.txt'],
    );
    expect('$url'.length, lessThan(4000));
    expect(url.queryParameters['body'], contains('and 380 more'));
  });
}

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/models/gamebanana/gamebanana.dart';
import 'package:zenith/screens/components/base_picker.dart';
import 'package:zenith/services/addons/addon_catalog.dart';
import 'package:zenith/services/bulk_update_check.dart' show updateCheckProperties;
import 'package:zenith/services/gamebanana/gamebanana_client.dart';
import 'package:zenith/services/gamebanana/gamebanana_endpoints.dart';
import 'package:zenith/services/http/http_transport.dart';

import 'support/fake_http_transport.dart';
import 'support/fixtures.dart';

/// Holds every search until [release] completes.
class _HeldSearch extends FakeHttpTransport {
  _HeldSearch(this.searchPath);

  final String searchPath;
  final Completer<void> release = Completer<void>();

  @override
  Future<HttpResponse> get(Uri url, {Map<String, String> headers = const {}, Duration timeout = const Duration(seconds: 30)}) async {
    if (url.toString().contains(searchPath)) await release.future;
    return super.get(url, headers: headers, timeout: timeout);
  }
}

/// The base picker's own state (`BaseChoice`): what a search, a pasted link and a pick leave it showing.
void main() {
  final endpoints = GameBananaEndpoints(gameId: 19567);
  const baseModId = 528481;

  test('a pasted mod link that replaces a running word search leaves nothing searching', () async {
    final search = endpoints.search('ellen maid');
    final transport = _HeldSearch(search.path)
      ..stub(search, body: gbSearchOfMultiRecords(const [baseModId]))
      ..stub(endpoints.modsMulti(const [baseModId], updateCheckProperties), body: gbMultiRecordFixture(baseModId));
    final client = GameBananaClient(transport: transport, maxRetries: 0);
    final choice = BaseChoice();
    addTearDown(choice.dispose);

    choice.query.text = 'ellen maid';
    final words = choice.search(client);
    expect(choice.searching, isTrue);

    choice.query.text = 'https://gamebanana.com/mods/$baseModId';
    await choice.search(client);
    transport.release.complete();
    await words;

    expect(choice.searching, isFalse, reason: 'the spinner goes and the notices can show');
    expect(choice.modId, baseModId);
    expect(choice.record, isNotNull);
  });

  test("an addon's own file can't be the base, and the other files of its page can", () async {
    final page = GbMod.fromJson(parseObject(loadGbFixture('addon_page_531649')))!;
    final addon = addonCatalog[AddonId.rabbitFx]!.pickFile(page.files)!;
    final other = page.files!.firstWhere((file) => !isAddonFile(AddonId.rabbitFx, name: file.file, description: file.description));
    final transport = FakeHttpTransport()
      ..stub(
        endpoints.modsMulti(const [531649], updateCheckProperties),
        body: gbMultiRecordFixture(baseModId).replaceAll('$baseModId', '531649'),
      );
    final choice = BaseChoice();
    addTearDown(choice.dispose);
    await choice.pick(GameBananaClient(transport: transport, maxRetries: 0), 531649, null);

    choice.pickFile(addon);
    expect(choice.file, isNull);
    expect(choice.refusalOf(addon), 'mods.base_picker.file_addon');
    choice.pickFile(other);
    expect(choice.file, other);
  });
}

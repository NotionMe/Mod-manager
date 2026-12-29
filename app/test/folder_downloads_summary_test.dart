import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/l10n/app_localizations.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/gamebanana/gb_mod.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/screens/components/folder_downloads_summary.dart';

import 'support/origin_shorthand.dart';

/// What a layer of a folder's stack is called where it is shown: the details panel, the mod's page,
/// the update dialog, the tracking dialog's step 3 and the menus.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppLocalizations loc;

  setUpAll(() async {
    loc = AppLocalizations(const Locale('en'));
    await loc.load();
  });

  ModDownload patch({int modId = 605460, int? fileId = 1473174, String? versionLabel}) => patchFixture(
        modId: modId,
        modIdConfidence: OriginConfidence.exact,
        fileId: fileId,
        versionLabel: versionLabel,
        versionConfidence: OriginConfidence.exact,
      );

  ModOrigin origin({int? modId = 585282, List<ModDownload> patches = const []}) => originFixture(
        source: 'gamebanana',
        modId: modId,
        modIdConfidence: OriginConfidence.exact,
        fileId: 1433843,
        versionConfidence: OriginConfidence.exact,
        provenance: OriginProvenance.downloaded,
        patches: patches,
      );

  const folder = 'Pulchra-BottomHeavy(NSFW)';

  test('a page in hand names a layer first', () {
    final layer = origin(patches: [patch()]).downloads[1].copyWith(name: 'An older saved title');
    expect(downloadName(loc, layer, folderName: folder, fetched: 'Pulchra Bottom Heavy - Reworked'),
        'Pulchra Bottom Heavy - Reworked');
  });

  test('a saved name is used with no page in hand', () {
    final layer = origin(patches: [patch()]).downloads[1].copyWith(name: 'Pulchra Bottom Heavy - Reworked');
    expect(downloadName(loc, layer, folderName: folder), 'Pulchra Bottom Heavy - Reworked');
  });

  test('with no name in hand a layer with an id is named by it, the base too', () {
    // A patch installed as its own folder, with the mod it patches fetched in,
    // names the folder after the patch's archive, so the folder name would put the patch's name on the base.
    final block = origin(patches: [patch()]);
    expect(downloadName(loc, block.downloads[0], folderName: folder), 'GameBanana mod #585282');
    expect(downloadName(loc, block.downloads[1], folderName: folder), 'GameBanana mod #605460');
  });

  test('only a base with no id at all falls back to the folder name', () {
    final block = origin(modId: null, patches: [const ModDownload(role: DownloadRole.patch)]);
    expect(downloadName(loc, block.downloads[0], folderName: folder), folder);
    expect(downloadName(loc, block.downloads[1], folderName: folder), 'Patch from a local file');
  });

  test('two layers of one page are each named by their file', () {
    // A lone fix file from the base's own page: both rows carry the page's name,
    // so each names its file, with the variant text beneath.
    final samePage = origin(patches: [patch(modId: 585282, fileId: 1500000, versionLabel: 'Hair fix')]);
    const page = GbMod(idRow: 585282, name: 'Ellen Maid', files: [
      GbFile(idRow: 1433843, file: 'ellen_main.zip', description: 'Main file'),
      GbFile(idRow: 1500000, file: 'hair_fix.zip', description: 'Hair fix'),
    ]);

    final base = sharedPageFile(samePage, samePage.downloads[0], page: page);
    final fix = sharedPageFile(samePage, samePage.downloads[1], page: page);
    expect((base?.name, base?.detail), ('ellen_main.zip', 'Main file'));
    expect((fix?.name, fix?.detail), ('hair_fix.zip', 'Hair fix'));
    expect(layerLine('Ellen Maid', fix), 'Ellen Maid · hair_fix.zip');
  });

  test('a layer whose page no other layer shares needs no file to tell it apart', () {
    final block = origin(patches: [patch()]);
    expect(sharedPageFile(block, block.downloads[1]), isNull);
    expect(layerLine('Pulchra', null), 'Pulchra');
  });

  test('without the page, the saved variant text names the file', () {
    final samePage = origin(patches: [patch(modId: 585282, fileId: 1500000, versionLabel: 'Hair fix')]);
    expect(sharedPageFile(samePage, samePage.downloads[1])?.name, 'Hair fix');
  });
}

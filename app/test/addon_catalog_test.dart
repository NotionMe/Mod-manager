import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/gamebanana/gb_mod.dart';
import 'package:zenith/models/gamebanana/gb_page.dart';
import 'package:zenith/services/addons/addon_catalog.dart';

import 'support/fixtures.dart';

/// Which file of an addon's page is the addon, tested against the captured pages. An author who names a file
/// differently must end in "not supported yet", never in another file being installed.
void main() {
  GbMod page(int modId) =>
      GbMod.fromJson(parseObject(loadGbFixture('addon_page_$modId')))!;
  final rabbitPage = page(531649);
  final censorPage = page(527935);

  final pickRabbit = addonCatalog[AddonId.rabbitFx]!.pickFile;
  final pickCensor = addonCatalog[AddonId.censorRemover]!.pickFile;

  GbFile file(
    int id,
    String? name, {
    String? description,
    bool archived = false,
  }) => GbFile(
    idRow: id,
    file: name,
    description: description,
    isArchived: archived,
  );

  group('on the captured pages', () {
    test('each rule picks its one file', () {
      expect(pickRabbit(rabbitPage.files)!.idRow, 1864930); // v710.zip
      expect(
        pickCensor(censorPage.files)!.idRow,
        1916144,
      ); // censor_remover_v340.zip
      expect(
        pickNoOutlinesFile(censorPage.files)!.idRow,
        1656629,
      ); // no_outlines_0ef81.zip
    });

    test(
      'archived files are never picked, also when they come in the same list',
      () {
        expect(rabbitPage.archivedFiles, isNotEmpty);
        expect(pickRabbit(rabbitPage.archivedFiles), isNull);
        expect(pickRabbit(rabbitPage.allFiles)!.idRow, 1864930);
      },
    );

    test('an archived version is still an addon file', () {
      final old = rabbitPage.archivedFiles!.singleWhere(
        (f) => f.file == 'v614_cac91.zip',
      );
      expect(
        isAddonFile(
          AddonId.rabbitFx,
          name: old.file,
          description: old.description,
        ),
        isTrue,
      );
      expect(pickRabbit([old]), isNull);
    });

    test("RabbitFX's demos and fixers are not addon files", () {
      final others = rabbitPage.files!
          .where((f) => f.idRow != 1864930)
          .toList();
      expect(others, hasLength(5));
      for (final f in others) {
        expect(
          isAddonFile(
            AddonId.rabbitFx,
            name: f.file,
            description: f.description,
          ),
          isFalse,
          reason: f.file,
        );
      }
    });

    test('No Outlines is not Censor Remover', () {
      final noOutlines = pickNoOutlinesFile(censorPage.files)!;
      expect(
        isAddonFile(
          AddonId.censorRemover,
          name: noOutlines.file,
          description: noOutlines.description,
        ),
        isFalse,
      );
    });
  });

  group('a rule', () {
    final rules =
        <
          String,
          (
            GbFile? Function(List<GbFile>?),
            GbFile Function(int, {bool archived}),
          )
        >{
          'RabbitFX': (
            pickRabbit,
            (id, {archived = false}) => file(
              id,
              'v$id.zip',
              description: 'Main file',
              archived: archived,
            ),
          ),
          'Censor Remover': (
            pickCensor,
            (id, {archived = false}) =>
                file(id, 'censor_remover_v$id.zip', archived: archived),
          ),
          'No Outlines': (
            pickNoOutlinesFile,
            (id, {archived = false}) =>
                file(id, 'no_outlines.zip', archived: archived),
          ),
        };

    for (final MapEntry(key: name, value: (pick, matching)) in rules.entries) {
      test('$name picks nothing unless exactly one current file matches', () {
        expect(pick(null), isNull);
        expect(pick([]), isNull);
        expect(
          pick([file(1, 'something_else.zip', description: 'Main file')]),
          isNull,
        );
        expect(pick([matching(1)])!.idRow, 1);
        expect(pick([matching(1), matching(2)]), isNull);
        expect(pick([matching(1, archived: true), matching(2)])!.idRow, 2);
      });
    }

    test("No Outlines' name counts only as it is", () {
      GbFile? pick(String name) => pickNoOutlinesFile([file(1, name)]);
      expect(pick('no_outlines_0ef81.zip')!.idRow, 1);
      for (final name in [
        'no_outlines_v2.zip',
        'no_outlines_old.zip',
        'my_no_outlines.zip',
        'no-outlines.zip',
      ]) {
        expect(pick(name), isNull, reason: name);
      }
    });

    test("RabbitFX's name counts only with its description", () {
      expect(
        pickRabbit([file(1, 'v711.zip', description: 'Glow demo')]),
        isNull,
      );
      expect(pickRabbit([file(1, 'v711.zip')]), isNull);
    });

    test('ignores capitals', () {
      expect(
        pickRabbit([file(1, 'V711.ZIP', description: 'main FILE')])!.idRow,
        1,
      );
      expect(pickCensor([file(1, 'Censor_Remover_V350.7Z')])!.idRow, 1);
      expect(pickNoOutlinesFile([file(1, 'No_Outlines.RAR')])!.idRow, 1);
    });
  });

  group('isAddonFile', () {
    bool rabbit(String? name) =>
        isAddonFile(AddonId.rabbitFx, name: name, description: 'Main file');
    bool censor(String? name) =>
        isAddonFile(AddonId.censorRemover, name: name, description: null);

    test(
      "takes a version, GameBanana's short code, and the three archive types",
      () {
        for (final name in [
          'v710.zip',
          'v710_0ef81.zip',
          'v710.7z',
          'v710.rar',
        ]) {
          expect(rabbit(name), isTrue, reason: name);
        }
        for (final name in [
          'censor_remover_v340.zip',
          'censor_remover_v3_4_0.7z',
          'censor_remover_v340_0ef81.rar',
        ]) {
          expect(censor(name), isTrue, reason: name);
        }
      },
    );

    test('refuses any other name', () {
      for (final name in [
        null,
        'v710',
        'v710.exe',
        'v710_preview.zip',
        'v711_2.zip',
        'v7.10.zip',
        'rabbitfx_v710.zip',
        'v710.zip.exe',
      ]) {
        expect(rabbit(name), isFalse, reason: '$name');
      }
      for (final name in [
        null,
        'censor_remover.zip',
        'censor_remover_v340_beta.zip',
        'my_censor_remover_v340.zip',
      ]) {
        expect(censor(name), isFalse, reason: '$name');
      }
    });
  });

  group('the catalog', () {
    test(
      'has every addon under its own id, and only its own page leads to it',
      () {
        expect(addonCatalog.keys, AddonId.values);
        for (final MapEntry(key: id, value: spec) in addonCatalog.entries) {
          expect(spec.id, id);
          expect(addonOfPage(spec.modId), id);
        }
        expect(addonOfPage(531649), AddonId.rabbitFx);
        expect(addonOfPage(527935), AddonId.censorRemover);
        expect(addonOfPage(1), isNull);
        expect(addonOfPage(null), isNull);
      },
    );

    test('a clash goes both ways', () {
      for (final spec in addonCatalog.values) {
        expect(spec.clashesWith, isNot(spec.id));
        expect(addonCatalog[spec.clashesWith]!.clashesWith, spec.id);
      }
    });
  });
}

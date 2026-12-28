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
  final pickHideUid = addonCatalog[AddonId.hideUid]!.pickFile;
  final pickViewer = addonCatalog[AddonId.agentViewer]!.pickFile;
  final pickHideUi = addonCatalog[AddonId.universalHideUi]!.pickFile;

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
      for (final (modId, pick, name) in [
        (553291, pickHideUid, 'hideuid_eb98e.7z'),
        (600543, pickViewer, 'agentviewer_v3_4_1.zip'),
        (565870, pickHideUi, 'universal_hide_ui_v340.zip'),
      ]) {
        expect(pick(page(modId).allFiles)!.file, name);
      }
    });

    test('which files of HideUID and Agent Viewer are the addon', () {
      List<String?> others(AddonId id) => [
        for (final file in page(addonCatalog[id]!.modId).allFiles!)
          if (!isAddonFile(id, name: file.file, description: file.description))
            file.file,
      ];
      expect(page(553291).archivedFiles, hasLength(12));
      expect(others(AddonId.hideUid), [
        'hideuid_cnrel_-X16aPE.zip',
        'hideuid_cnrel_fixed_-7Du4qt.zip',
      ]);
      expect(page(600543).archivedFiles, hasLength(3));
      expect(others(AddonId.agentViewer), [
        'agentviewer_v3_x_trackball_rotation.zip',
      ]);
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
          'Universal Hide UI': (
            pickHideUi,
            (id, {archived = false}) =>
                file(id, 'universal_hide_ui_v$id.zip', archived: archived),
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

    for (final (name, pick, stem) in [
      ('HideUID', pickHideUid, 'hideuid'),
      ('Agent Viewer', pickViewer, 'agentviewer_v3'),
    ]) {
      test('$name picks the newest current file that fits', () {
        expect(pick(null), isNull);
        expect(pick([file(1, 'something_else.zip')]), isNull);
        expect(
          pick([
            file(2, '$stem.zip'),
            file(3, '${stem}_0ef81.zip'),
            file(1, '$stem.7z'),
            file(4, '$stem.zip', archived: true),
            file(5, 'something_else.zip'),
          ])!.idRow,
          3,
        );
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

    for (final (id, fits, others) in [
      (
        AddonId.hideUid,
        ['hideuid.zip', 'HideUID_019ea_-LsQfXr.7z', 'hideuid_v3_3.rar'],
        [
          'hideuid_cnrel_-X16aPE.zip',
          'HideUID_CNREL.zip',
          'hideuid_v4_cnrel.zip',
          'my_hideuid.zip',
          'hideuid.exe',
        ],
      ),
      (
        AddonId.agentViewer,
        [
          'agentviewer_v3_2.zip',
          'agent_viewer_v3_5_0ef81.zip',
          'AgentViewer_V4.7z',
        ],
        [
          'agentviewer.zip',
          'agentviewer_v3_x_trackball_rotation.zip',
          'agentviewer_v3_beta.zip',
          'my_agentviewer_v3.zip',
        ],
      ),
      (
        AddonId.universalHideUi,
        ['universal_hide_ui_v340.zip', 'universal_hide_ui_v3_4_0ef81.7z'],
        [
          'universal_hide_ui.zip',
          'universal_hide_ui_v340_beta.zip',
          'hide_ui_v340.zip',
        ],
      ),
    ]) {
      test('goes by the name of ${addonCatalog[id]!.name}', () {
        for (final (names, isIt) in [(fits, true), (others, false)]) {
          for (final name in names) {
            expect(
              isAddonFile(id, name: name, description: null),
              isIt,
              reason: name,
            );
          }
        }
      });
    }
  });

  group('the catalog', () {
    test(
      'has every addon under its own id, and only its own page leads to it',
      () {
        expect(addonCatalog.keys, AddonId.mods);
        for (final MapEntry(key: id, value: spec) in addonCatalog.entries) {
          expect(spec.id, id);
          expect(addonOfPage(spec.modId), id);
        }
        expect(addonOfPage(531649), AddonId.rabbitFx);
        expect(addonOfPage(527935), AddonId.censorRemover);
        expect(addonOfPage(553291), AddonId.hideUid);
        expect(addonOfPage(600543), AddonId.agentViewer);
        expect(addonOfPage(565870), AddonId.universalHideUi);
        expect(addonOfPage(1), isNull);
        expect(addonOfPage(null), isNull);
      },
    );

    test('only RabbitFX and Censor Remover clash, with each other', () {
      expect(
        {for (final spec in addonCatalog.values) spec.id: ?spec.clashesWith},
        {
          AddonId.rabbitFx: AddonId.censorRemover,
          AddonId.censorRemover: AddonId.rabbitFx,
        },
      );
    });

    test('Universal Hide UI has no settings, and ReShade no window yet', () {
      expect(AddonId.values.where((id) => !addonHasSettings(id)), [
        AddonId.universalHideUi,
        AddonId.reShade,
      ]);
    });
  });
}

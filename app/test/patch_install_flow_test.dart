import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/l10n/app_localizations.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/gamebanana/gamebanana.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_metadata.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/services/origin_write.dart';
import 'package:zenith/screens/dialogs/patch_install_flow.dart';
import 'package:zenith/screens/dialogs/patch_install_prompt.dart';
import 'package:zenith/services/addons/addon_store.dart';
import 'package:zenith/services/backup/snapshot_service.dart';
import 'package:zenith/services/folder_contents.dart';
import 'package:zenith/services/layer_store.dart';
import 'package:zenith/services/mod_metadata_service.dart';
import 'package:zenith/services/patch_destination_ranking.dart';
import 'package:zenith/services/patch_detection.dart';
import 'package:zenith/services/patch_placement.dart';
import 'package:zenith/services/patch_scan.dart';
import 'package:zenith/services/update_apply/update_applier.dart';
import 'package:zenith/services/update_check.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/notifications.dart';
import 'package:zenith/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/addon_record.dart';
import 'support/library_override.dart';
import 'support/origin_shorthand.dart';
import 'support/test_container.dart';

/// **The patch install, shared by both ways a mod gets into the library.**
///
/// The copy sits in the middle of it — the question has to be asked before, and
/// every write it leads to can only happen after — so this is two halves that
/// have to agree about the same folder. It went wrong once already by being
/// written twice, in two screens, and this file is mostly about the halves
/// lining up:
///
/// - a folder going *into* an existing mod must be taken out of the import, or
///   it lands twice;
/// - a folder whose write was refused must be left *in* it, or it is lost;
/// - nothing may be said about a mod the import did not actually create.
///
/// The other subject here is what the two entry points do **not** share: a
/// download from the Marketplace knows which mod page it came from, and a folder
/// dragged off a disk does not. The second one still installs; it just has no
/// identity to record.
class _FakeActivation implements ModActivationPort {
  final Set<String> active = {};

  @override
  Future<bool> isActive(String modName) async => active.contains(modName);

  @override
  Future<bool> activate(String modName) async => active.add(modName);

  @override
  Future<bool> deactivate(String modName) async => active.remove(modName);
}

/// A patch write that ends in [failure].
class _FailsApplier extends UpdateApplier {
  _FailsApplier(this.failure, {required super.snapshots, this.snapshot}) : super(activation: _FakeActivation());

  final UpdateApplyFailure failure;
  final ModSnapshot? snapshot;

  @override
  Future<UpdateApplyResult> applyPatchInto({
    required String modName,
    required Directory modFolder,
    required Directory source,
    required FolderContents incoming,
    required FolderContents existing,
    required PatchPlacement placement,
    DownloadKey? layer,
    void Function(UpdateWriteStep step)? onStep,
  }) async => UpdateApplyResult.failed(failure, snapshot: snapshot);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations loc;

  setUpAll(() async {
    loc = AppLocalizations(const Locale('en'));
    await loc.load();
  });

  late Directory tmp;
  late String modsPath;
  late Directory sources;
  late UpdateApplier applier;
  late Map<String, ModOrigin?> origins;
  late NotificationCenter notify;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('zzz_patch_flow_');
    modsPath = p.join(tmp.path, 'mods');
    await Directory(modsPath).create(recursive: true);
    sources = Directory(p.join(tmp.path, 'extract'))..createSync();
    applier = UpdateApplier(
      snapshots: SnapshotService(rootPath: p.join(tmp.path, 'backups')),
      activation: _FakeActivation(),
    );
    origins = {};
    final container = testContainer();
    addTearDown(container.dispose);
    notify = container.read(notificationsProvider.notifier);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  void write(String root, String relative, String contents) {
    final file = File(p.join(root, relative.replaceAll('/', p.separator)));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(contents);
  }

  String? read(String root, String relative) {
    final file = File(p.join(root, relative.replaceAll('/', p.separator)));
    return file.existsSync() ? file.readAsStringSync() : null;
  }

  /// A mod already in the library, with whatever origin block it carries.
  String library(String name, Map<String, String> files, {ModOrigin? origin}) {
    for (final entry in files.entries) {
      write(p.join(modsPath, name), entry.key, entry.value);
    }
    origins[name] = origin;
    return name;
  }

  /// A folder an import is about to create, still in its temp directory.
  String incoming(String name, Map<String, String> files) {
    final root = p.join(sources.path, name);
    Directory(root).createSync(recursive: true);
    for (final entry in files.entries) {
      write(root, entry.key, entry.value);
    }
    return root;
  }

  /// Stands in for the sidecar. Records the amendment each mod ends up with.
  Future<OriginWriteResult> amend(
    String modName,
    ModOrigin? Function(ModOrigin? current) update,
  ) async {
    origins[modName] = update(origins[modName]);
    return OriginWriteResult.written;
  }

  const patchFromAPage = PatchIdentity(
    modId: 5100,
    file: GbFile(idRow: 91000, version: '1.2', description: 'white hair ver'),
    archiveMd5: 'abc123',
  );

  Future<PatchInstallDecision> decide({
    required List<String> folders,
    required Map<String, PatchDestination> answers,
  }) =>
      resolvePatchDestinations(
        scan: PlannedPatchScan(
          iniPatches: {for (final f in folders) p.basename(f)},
        ),
        destinations: answers,
        folders: folders,
        modsPath: modsPath,
      );

  /// Which library folder the prompt offers first.
  ///
  /// Composition over a real directory: the fingerprint comes out of the walk
  /// the patch verdict was reached on, the names out of the library on disk, and
  /// the author's requirement is matched against **recorded origins**. The
  /// ordering rule itself is `patch_destination_ranking_test.dart`.
  group('which folder a patch is offered', () {
    ModInfo mod(String name, {int? modId}) => ModInfo(
          id: name,
          name: name,
          characterId: 'ellen',
          isActive: false,
          origin: modId == null
              ? null
              : originFixture(
                  source: 'gamebanana',
                  modId: modId,
                  modIdConfidence: OriginConfidence.exact,
                  provenance: OriginProvenance.downloaded,
                ),
        );

    Future<List<DestinationRank>> rank(
      String patchFolder, {
      required List<ModInfo> library,
      List<GbRequirement> requirements = const <GbRequirement>[],
    }) async {
      final scan = await scanPlannedMods([
        PlannedMod(name: p.basename(patchFolder), sources: {patchFolder: ''}),
      ]);
      final ranked = await rankPatchDestinations(
        scan: scan,
        library: library,
        modsPath: modsPath,
        patchRequirements: requirements,
      );
      return ranked[p.basename(patchFolder)]!;
    }

    test('the folder holding the files the patch replaces comes first',
        () async {
      library('Ellen Bikini', {'ellen.ini': 'x', 'EllenHairADiffuse.dds': 'a'});
      library('Ellen School', {
        'ellen.ini': 'x',
        'Textures/EllenBodyADiffuse.dds': 'a',
        'EllenHairADiffuse.dds': 'a',
      });
      final patch = incoming('Ellen Fix', {
        'EllenBodyADiffuse.dds': 'new',
        'EllenHairADiffuse.dds': 'new',
      });

      final ranked = await rank(
        patch,
        library: [mod('Ellen Bikini'), mod('Ellen School')],
      );

      expect(ranked.first.modId, 'Ellen School');
      expect(ranked.first.matched, 2,
          reason: 'matched by name, wherever the folder keeps them');
      expect(ranked.last.matched, 1);
    });

    test('the mod the author linked leads, matching nothing at all', () async {
      library('Ellen School', {'ellen.ini': 'x', 'EllenBodyADiffuse.dds': 'a'});
      library('Ellen Bikini', {'ellen.ini': 'x'}, );
      final patch = incoming('Ellen Fix', {'EllenBodyADiffuse.dds': 'new'});

      final ranked = await rank(
        patch,
        library: [mod('Ellen School'), mod('Ellen Bikini', modId: 585282)],
        requirements: const [
          GbRequirement(
            label: 'Ellen Bikini',
            url: 'https://gamebanana.com/mods/585282',
          ),
        ],
      );

      expect(ranked.first.modId, 'Ellen Bikini');
      expect(ranked.first.requiredByAuthor, isTrue);
      expect(ranked.first.matched, 0);
    });

    test('an untracked folder can never answer for a requirement', () async {
      // Nothing on it says what it is, so nothing can match the author's link —
      // and it is still offered, like every other folder.
      library('Ellen School', {'ellen.ini': 'x', 'EllenBodyADiffuse.dds': 'a'});
      final patch = incoming('Ellen Fix', {'EllenBodyADiffuse.dds': 'new'});

      final ranked = await rank(
        patch,
        library: [mod('Ellen School')],
        requirements: const [
          GbRequirement(
            label: 'Some mod',
            url: 'https://gamebanana.com/mods/585282',
          ),
        ],
      );

      expect(ranked.single.requiredByAuthor, isFalse);
      expect(ranked.single.matched, 1);
    });

    test('a requirement that names no mod changes nothing', () async {
      library('Ellen School', {'ellen.ini': 'x', 'EllenBodyADiffuse.dds': 'a'});
      final patch = incoming('Ellen Fix', {'EllenBodyADiffuse.dds': 'new'});

      final ranked = await rank(
        patch,
        library: [mod('Ellen School', modId: 585282)],
        requirements: const [
          GbRequirement(
            label: 'XXMI',
            url: 'https://github.com/SpectrumQT/XXMI-Launcher',
          ),
        ],
      );

      expect(ranked.single.requiredByAuthor, isFalse);
    });

    test('a folder that is gone is offered with nothing said about it',
        () async {
      // The list must hold every folder the user can see, and a folder we could
      // not read is one we know nothing about rather than one to hide.
      final patch = incoming('Ellen Fix', {'EllenBodyADiffuse.dds': 'new'});

      final ranked = await rank(patch, library: [mod('Never Existed')]);

      expect(ranked.single.modId, 'Never Existed');
      expect(ranked.single.hasSignal, isFalse);
    });

    test('an empty library is not walked at all', () async {
      final patch = incoming('Ellen Fix', {'EllenBodyADiffuse.dds': 'new'});
      final scan = await scanPlannedMods([
        PlannedMod(name: 'Ellen Fix', sources: {patch: ''}),
      ]);

      final ranked = await rankPatchDestinations(
        scan: scan,
        library: const [],
        modsPath: modsPath,
      );

      expect(ranked, isEmpty);
    });
  });

  group('what the answers mean for the copy', () {
    test('a folder going into an existing mod is taken out of the import',
        () async {
      // Otherwise it lands twice: once written over the mod the user picked,
      // and once as a new mod folder of its own.
      library('Ellen', {'ellen.ini': 'x', 'Body.dds': 'v1'});
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});

      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );

      expect(decision.writes.keys, ['Ellen Fix']);
      expect(decision.excludes(folder), isTrue);
      expect(decision.refused, isEmpty);
    });

    test('an answer into a mod none of whose files the patch matches is refused with the names its sentence needs',
        () async {
      // Resolved before anything is copied, so the refusal can send the question back with nothing installed.
      library('Ellen', {'ellen.ini': 'x', 'Body.dds': 'v1'});
      final folder = incoming('Some Other Fix', {'Totally Unrelated.dds': 'x'});

      final decision = await decide(
        folders: [folder],
        answers: {
          'Some Other Fix':
              const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );

      expect(decision.writes, isEmpty);
      expect(decision.refused.keys, ['Some Other Fix']);
      expect(decision.refused['Some Other Fix']!.reason, PatchRefusal.wrongMod);
      expect(decision.refused['Some Other Fix']!.mod, 'Ellen');
    });

    test('a mod folder holding its own files twice is refused, not asked about',
        () async {
      // No install path creates that shape — the import picker settles
      // separate-or-combined before anything is copied — so the folder was
      // assembled by hand and is what needs sorting out.
      library('Ellen', {
        'sfw/Body.dds': 'v1',
        'nsfw/Body.dds': 'v1',
      });
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});

      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );

      expect(decision.refused['Ellen Fix']?.reason, PatchRefusal.brokenMod);
      expect(decision.writes, isEmpty);
    });

    test('a mod deleted between the question and the answer is refused',
        () async {
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});

      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Gone', modName: 'Gone'),
        },
      );

      expect(decision.refused['Ellen Fix']?.reason, PatchRefusal.goneMod);
      expect(decision.refused['Ellen Fix']?.mod, 'Gone');
    });

    test('a new-mod answer leaves the import, to be made over its base', () async {
      // Its folder is made base first after the import, so the import must not make one of the patch alone.
      final folder = incoming('Ellen Fix', {'fix.ini': 'x'});

      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': InstallAsNewMod(
            base: const ModDownload(modId: 7100, modIdConfidence: OriginConfidence.user),
            baseName: 'Ellen Swimsuit',
            baseFile: const GbFile(idRow: 91000, file: 'ellen_swimsuit.zip'),
          ),
        },
      );

      expect(decision.writes, isEmpty);
      expect(decision.excludes(folder), isTrue);
      expect(decision.overBase['Ellen Fix']!.sources, {folder: ''});
      expect(decision.newMods['Ellen Fix']!.base.modId, 7100);
    });
  });

  group('the writes, after the copy', () {
    test('the patch is written where the mod keeps its files', () async {
      // The mod keeps its textures in a subfolder and the patch ships at the
      // root. Written at the root it lands *beside* the mod instead of over
      // it — every reference still resolves to the original and nothing
      // changes in the game, with no error anywhere.
      library('Ellen', {'ellen.ini': 'x', 'Textures/Body.dds': 'v1'});
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );

      final lines = await applyPatchInstall(
        loc,
        notify,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
        patch: patchFromAPage,
      );

      expect(read(p.join(modsPath, 'Ellen'), 'Textures/Body.dds'), 'v2');
      expect(read(p.join(modsPath, 'Ellen'), 'Body.dds'), isNull,
          reason: 'the patch never adds a second copy beside the real one');
      expect(lines.map((l) => l.title), contains(loc.t('mods.snackbar.patch_applied_title')));
    });

    test('the mod a patch went into has its keys read again', () async {
      library('Ellen', {'ellen.ini': 'x', 'Textures/Body.dds': 'v1'});
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );
      final keysDropped = <String>[];

      await applyPatchInstall(
        loc,
        notify,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
        patch: patchFromAPage,
        onPatched: keysDropped.add,
      );

      expect(keysDropped, ['Ellen']);
    });

    test('the write into an existing mod runs marked as writing that mod', () async {
      // What holds a press on that mod's switch until the write is done.
      library('Ellen', {'ellen.ini': 'x', 'Textures/Body.dds': 'v1'});
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );
      final marked = <String>[];
      String? readDuringWrite;

      await applyPatchInstall(
        loc,
        notify,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
        patch: patchFromAPage,
        whileWriting: (modId, write) async {
          marked.add(modId);
          final result = await write();
          readDuringWrite = read(p.join(modsPath, 'Ellen'), 'Textures/Body.dds');
          return result;
        },
      );

      expect(marked, ['Ellen']);
      expect(readDuringWrite, 'v2', reason: 'the write ran inside the mark');
    });

    test('a mod that became an addon since the answer is left alone, and the card says so', () async {
      library('Ellen', {'ellen.ini': 'x', 'Body.dds': 'v1'});
      final decision = await decide(
        folders: [incoming('Ellen Fix', {'Body.dds': 'v2'})],
        answers: {'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen')},
      );
      final container = testContainer(overrides: [
        libraryOf([ModInfo(id: 'Ellen', name: 'Ellen', characterId: 'ellen', isActive: false, uid: 'a1')]),
        addonStoreProvider.overrideWithValue(AddonStore(path: p.join(tmp.path, 'addons.json'))),
      ]);
      addTearDown(container.dispose);
      await recordAsAddon(container, 'Ellen');
      final kept = <String>[];

      final lines = await applyPatchInstall(
        loc,
        notify,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
        patch: patchFromAPage,
        onFailed: kept.add,
        whileWriting: (modId, write) => whilePatchingMod(container, modId, write),
      );

      expect((lines.single.kind, lines.single.body), (
        NotificationKind.error,
        '“Ellen” is an addon now, so it can only be changed on the Addons page.',
      ));
      expect(read(p.join(modsPath, 'Ellen'), 'Body.dds'), 'v1');
      expect(kept, hasLength(1), reason: 'its archive stays for another try');
    });

    /// Ellen patched with [write], the record answering [recorded].
    Future<({List<NotificationLines> lines, List<String> into})> patched(
      UpdateApplier write, {
      OriginWriteResult recorded = OriginWriteResult.written,
    }) async {
      library('Ellen', {'ellen.ini': 'x', 'Body.dds': 'v1'});
      final decision = await decide(
        folders: [incoming('Ellen Fix', {'Body.dds': 'v2'})],
        answers: {'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen', characterId: 'ellen')},
      );
      final into = <String>[];
      final lines = await applyPatchInstall(
        loc,
        notify,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: write,
        amend: (mod, update) async => recorded == OriginWriteResult.written ? amend(mod, update) : recorded,
        patch: patchFromAPage,
        onPatchedInto: into.add,
      );
      return (lines: lines, into: into);
    }

    test("a mod whose data can't be saved is left alone, and the card says why and offers the guide", () async {
      for (final (failure, title) in [
        (UpdateApplyFailure.recordBlocked, 'Nothing was changed'),
        (UpdateApplyFailure.diskFull, 'Not enough space'),
      ]) {
        final result = await patched(_FailsApplier(failure, snapshots: SnapshotService(rootPath: p.join(tmp.path, 'backups'))));
        final line = result.lines.single;
        expect((line.kind, line.title, line.characterId), (NotificationKind.error, title, 'ellen'));
        expect(line.body, contains('Ellen'));
        expect([for (final a in line.actions) a.label], ['How to fix it']);
        expect(result.into, isEmpty);
      }
    });

    test('a patch whose record was not saved is an error, not "Patch applied", and keeps the verdict', () async {
      final result = await patched(applier, recorded: OriginWriteResult.writeFailed);

      expect(read(p.join(modsPath, 'Ellen'), 'Body.dds'), 'v2');
      final line = result.lines.single;
      expect((line.kind, line.title), (NotificationKind.error, 'Files put in, but not recorded'));
      expect([for (final a in line.actions) a.label], ['How to fix it']);
      expect(result.into, isEmpty);
    });

    test('a mod whose patch write failed part-way has its keys read again', () async {
      library('Ellen', {'ellen.ini': 'x', 'Textures/Body.dds': 'v1'});
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );
      final keysDropped = <String>[];
      final snapshot = ModSnapshot(
          modName: 'Ellen', modUid: 'u1', id: 's1', takenAt: DateTime.utc(2026), sizeBytes: 1, directory: Directory('/nonexistent'));

      final lines = await applyPatchInstall(
        loc,
        notify,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: _FailsApplier(UpdateApplyFailure.copy,
            snapshots: SnapshotService(rootPath: p.join(tmp.path, 'backups')), snapshot: snapshot),
        amend: amend,
        patch: patchFromAPage,
        onPatched: keysDropped.add,
        restore: (broken) => broken == null ? null : NotificationAction('Restore ${broken.modId} to ${broken.snapshot.id}', () {}),
      );

      expect(lines.map((l) => l.title), ['“Ellen” is broken and turned off']);
      expect([for (final a in lines.single.actions) a.label], contains('Restore Ellen to s1'));
      expect(keysDropped, ['Ellen']);
    });

    /// A container holding a session verdict for Ellen and for a mod the install doesn't touch.
    ProviderContainer withVerdicts() {
      final container = testContainer();
      addTearDown(container.dispose);
      container.read(modUpdateChecksProvider.notifier).state = {
        'Ellen': const UpdateCheck(outcome: UpdateOutcome.upToDate),
        'Lycaon': const UpdateCheck(outcome: UpdateOutcome.upToDate),
      };
      return container;
    }

    test("the mod a patch went into loses its session verdict, and only it", () async {
      // The verdict names the folder's layers, and the patch is one it doesn't know.
      library('Ellen', {'ellen.ini': 'x', 'Textures/Body.dds': 'v1'});
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );
      final container = withVerdicts();

      await applyPatchInstall(
        loc,
        notify,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
        patch: patchFromAPage,
        onPatchedInto: (modId) => forgetUpdateCheck(container, modId),
      );

      expect(container.read(modUpdateChecksProvider).keys, ['Lycaon']);
    });

    test('a mod whose patch write failed keeps its session verdict', () async {
      // Nothing was recorded on it, so its layers are what the verdict names.
      library('Ellen', {'ellen.ini': 'x', 'Textures/Body.dds': 'v1'});
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );
      final container = withVerdicts();

      await applyPatchInstall(
        loc,
        notify,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: _FailsApplier(UpdateApplyFailure.copy, snapshots: SnapshotService(rootPath: p.join(tmp.path, 'backups'))),
        amend: amend,
        patch: patchFromAPage,
        onPatchedInto: (modId) => forgetUpdateCheck(container, modId),
      );

      expect(container.read(modUpdateChecksProvider).keys, {'Ellen', 'Lycaon'});
    });

    test('a mod page download is recorded against the mod it went into',
        () async {
      library('Ellen', {'ellen.ini': 'x', 'Body.dds': 'v1'},
          origin: originFixture(
            provenance: OriginProvenance.downloaded,
            source: 'gamebanana',
            modId: 4001,
            modIdConfidence: OriginConfidence.exact,
          ));
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );

      await applyPatchInstall(
        loc,
        notify,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
        patch: patchFromAPage,
      );

      final origin = origins['Ellen']!;
      expect(origin.modId, 4001,
          reason: 'the folder is still the base mod — that is what its origin '
              'says and what it mostly is');
      expect(origin.ingest?.patchShaped ?? false, isFalse,
          reason: 'the mirror-image mistake: that flag says the folder *is* a '
              'patch missing its base, which is the opposite of this');
      expect(origin.needsBase, isFalse,
          reason: 'nothing about this folder is unanswered');
      final layer = origin.patches.single;
      expect(layer.modId, 5100);
      expect(layer.role, DownloadRole.patch,
          reason: 'it went on top of what was already there');
      expect(layer.modIdConfidence, OriginConfidence.exact,
          reason: 'the one path to exact for a layer nobody identified by '
              'hand: we performed this download and know what it was');
      expect(layer.version, '1.2');
      expect(layer.archiveMd5, 'abc123');
    });

    test('a folder dragged off a disk is recorded by its name, its uid and its files',
        () async {
      // It has no mod page, so the layer has no id and cannot be checked for updates.
      // The files it wrote are still recorded, which is what lets a base update put it back and Take out remove it.
      final was = originFixture(
        provenance: OriginProvenance.downloaded,
        source: 'gamebanana',
        modId: 4001,
        modIdConfidence: OriginConfidence.exact,
      ).withLayerUids();
      library('Ellen', {'ellen.ini': 'x', 'Body.dds': 'v1'}, origin: was);
      // On disk too, as the scan leaves it: the write reads the sidecar, and the store is filed under its base.
      await ModMetadataService().write(p.join(modsPath, 'Ellen'), ModMetadata(origin: was));
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );

      final lines = await applyPatchInstall(
        loc,
        notify,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
      );

      expect(read(p.join(modsPath, 'Ellen'), 'Body.dds'), 'v2',
          reason: 'the install itself is the same operation either way');
      final recorded = origins['Ellen']!;
      expect(recorded.base, was.base, reason: 'the mod underneath is untouched');
      final layer = recorded.patches.single;
      expect(layer.modId, isNull, reason: 'no invented identity');
      expect(layer.name, 'Ellen Fix', reason: 'named after what it was dropped as');
      expect(layer.uid, isNotNull);
      expect(layer.files.map((file) => file.path), ['Body.dds']);
      expect(recorded.ingest?.patchFiles, ['Body.dds']);
      // The mod's own Body.dds is kept under the recorded mod's layer, which is what Take out brings back.
      expect(recorded.base!.uid, was.base!.uid);
      expect(layer.uid, isNot(was.base!.uid));
      expect(await const LayerStore().held(Directory(p.join(modsPath, 'Ellen'))), {(was.base!.uid!, 'body.dds')});
      final store = File(p.join(
          LayerStore.directoryFor(Directory(p.join(modsPath, 'Ellen')), was.base!.uid!).path, 'Body.dds${LayerStore.suffix}'));
      expect(store.readAsStringSync(), 'v1');
      expect(lines.map((l) => l.title),
          contains(loc.t('mods.snackbar.patch_applied_title')));
    });

    test('an untracked mod can still be patched', () async {
      // Most of a library that predates origin tracking has no block at all.
      library('Hand Copied', {'mod.ini': 'x', 'Body.dds': 'v1'});
      final folder = incoming('Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Fix': const InstallIntoMod(
              modId: 'Hand Copied', modName: 'Hand Copied'),
        },
      );

      await applyPatchInstall(
        loc,
        notify,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
        patch: patchFromAPage,
      );

      expect(read(p.join(modsPath, 'Hand Copied'), 'Body.dds'), 'v2');
      expect(origins['Hand Copied']!.downloads.last.modId, isNotNull,
          reason: 'a block is created for it — the patch is a fact about the '
              'folder whether or not the folder was tracked');
    });

    test('a new-mod answer writes nothing here: its folder is made base first', () async {
      origins['Ellen Fix'] = const ModOrigin(provenance: OriginProvenance.importedFolder);

      final lines = await applyPatchInstall(
        loc,
        notify,
        decision: PatchInstallDecision(
          scan: const PlannedPatchScan(iniPatches: {'Ellen Fix'}),
          destinations: {
            'Ellen Fix': InstallAsNewMod(
              base: const ModDownload(modId: 7100, modIdConfidence: OriginConfidence.user),
              baseFile: const GbFile(idRow: 91000, file: 'ellen_swimsuit.zip'),
            ),
          },
        ),
        importedMods: const ['Ellen Fix'],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
      );

      expect(origins['Ellen Fix']!.ingest, isNull, reason: 'no record-first write of the patch alone');
      expect(lines, isEmpty);
    });

    test('nothing is said or written about a mod the import did not create',
        () async {
      // A folder that already existed is skipped rather than replaced, so it
      // is not there to be marked — and a warning naming it would point at
      // somebody else's mod.
      origins['Ellen Fix'] =
          const ModOrigin(provenance: OriginProvenance.importedFolder);

      final lines = await applyPatchInstall(
        loc,
        notify,
        decision: const PatchInstallDecision(
          scan: PlannedPatchScan(iniPatches: {'Ellen Fix'}),
        ),
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
      );

      expect(origins['Ellen Fix']!.ingest?.patchShaped ?? false, isFalse);
      expect(lines, isEmpty);
    });
  });

  group('what the user is told', () {
    List<NotificationLines> linesFor(PatchInstallDecision decision,
            {List<String> imported = const []}) =>
        patchInstallLines(loc,
            decision: decision, importedMods: imported, patchedInto: const {},
            failures: const []);

    test('no card calls an installed folder a patch: none is installed without its base', () async {
      final lines = linesFor(
        const PatchInstallDecision(
          scan: PlannedPatchScan(
            iniPatches: {'Ellen Fix'},
            assetPatches: {'Retexture': AssetPatchAssessment(assets: 1)},
          ),
        ),
        imported: ['Ellen Fix', 'Retexture'],
      );

      expect(lines, isEmpty);
    });

    test('a folder that is simply not a mod does not stay', () async {
      // "May be incomplete" describes a `previews` folder installed on its
      // own. There is nothing for the user to finish, so it can time out.
      final lines = linesFor(
        const PatchInstallDecision(
          scan: PlannedPatchScan(incomplete: {'previews'}),
        ),
        imported: ['previews'],
      );

      expect(lines.single.title, loc.t('mods.snackbar.import_no_ini_title'));
      expect(lines.single.stays, isFalse);
    });

    test('each refusal says which reason it was, in its own sentence naming the patch and the mod', () async {
      // They ask different things of the user: "you picked the wrong mod", "that mod's folder needs sorting out",
      // "pick another, that one is gone".
      final sentences = {
        for (final reason in PatchRefusal.values)
          reason: loc.t(PatchRefused(reason, 'Ellen Maid', file: 'Maid v2.zip').messageKey,
              params: {'patch': 'Ellen Fix', 'mod': 'Ellen Maid', 'file': 'Maid v2.zip'}),
      };

      expect(sentences.values.toSet(), hasLength(PatchRefusal.values.length));
      for (final reason in [PatchRefusal.wrongMod, PatchRefusal.brokenMod, PatchRefusal.goneMod]) {
        expect(sentences[reason], contains('Ellen Maid'), reason: '$reason');
        expect(sentences[reason], isNot(contains('{')), reason: '$reason fills every name it takes');
      }
      expect(sentences[PatchRefusal.brokenBase], contains('Maid v2.zip'));
    });

    test('the install says nothing about a refusal, which asks again instead of installing', () async {
      final lines = patchInstallLines(loc,
          decision: const PatchInstallDecision(
            scan: PlannedPatchScan(),
            refused: {'Ellen Fix': PatchRefused(PatchRefusal.wrongMod, 'Ellen')},
          ),
          importedMods: const [],
          patchedInto: const {},
          failures: const []);

      expect(lines, isEmpty);
    });

    test('a drop that could not ask names the patches it left out, and says nothing when it asked', () async {
      final line = patchNotAskedLine(
        loc,
        const PatchInstallDecision(scan: PlannedPatchScan(), notAsked: ['Ellen Fix', 'Hair Fix']),
      );

      expect(line?.title, 'Not installed: 2 mods look like patches');
      expect(line?.body, 'Ellen Fix, Hair Fix. Drop them again to choose what they patch.');
      expect(patchNotAskedLine(loc, const PatchInstallDecision(scan: PlannedPatchScan())), isNull);
    });

    test('the not-asked card is counted: one mod reads as one, and Ukrainian names the count at 21', () async {
      final one = patchNotAskedLine(loc, const PatchInstallDecision(scan: PlannedPatchScan(), notAsked: ['Ellen Fix']));
      expect(one?.title, 'Not installed: 1 mod looks like a patch');
      expect(one?.body, 'Ellen Fix. Drop it again to choose what it patches.');

      final uk = AppLocalizations(const Locale('uk'));
      await uk.load();
      final many = patchNotAskedLine(
        uk,
        PatchInstallDecision(scan: const PlannedPatchScan(), notAsked: [for (var i = 1; i <= 21; i++) 'Fix $i']),
      );
      expect(many?.title, 'Не встановлено: 21 мод схожий на патч');
    });

    test('a change with no card to look at reports its success', () async {
      // The patch went into somebody else's folder, so there is no new mod to
      // see — and the one thing they need to know is that a copy was saved.
      final lines = patchInstallLines(loc,
          decision: const PatchInstallDecision(scan: PlannedPatchScan()),
          importedMods: const [],
          patchedInto: const {
            'Ellen Fix': InstallIntoMod(modId: 'Ellen', modName: 'Ellen', characterId: 'ellen'),
          },
          failures: const []);

      expect(lines.single.title, loc.t('mods.snackbar.patch_applied_title'));
      expect(lines.single.body, contains('Ellen'));
      expect(lines.single.kind, NotificationKind.done);
      expect(lines.single.characterId, 'ellen', reason: "the target's portrait, not the download's");
      expect(lines.single.repeat?.key, 'patch-applied');
    });
  });
}

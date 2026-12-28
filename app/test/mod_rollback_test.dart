import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/services/backup/retention.dart';
import 'package:zenith/services/backup/snapshot_service.dart';
import 'package:zenith/services/mod_rollback.dart';
import 'package:zenith/services/mod_uid.dart';
import 'package:zenith/services/update_apply/update_applier.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/addon_record.dart';
import 'support/library_override.dart';
import 'support/recording_service.dart';
import 'support/temp_library.dart';
import 'support/test_container.dart';

/// The library's service with no library folder set.
class _NoLibrary extends RecordingService {
  _NoLibrary(super.temp);

  @override
  String? get modsPath => null;
}

/// History's Restore without its question and cards (`writeSnapshotBack`).
void main() {
  test('with no library folder set, a restore writes nothing and reads nothing again', () async {
    final temp = await TempLibrary.create(prefix: 'zzz_mod_rollback_');
    final service = _NoLibrary(temp);
    final mod = ModInfo(id: 'Ellen', name: 'Ellen', characterId: 'ellen', isActive: false);
    final container = testContainer(overrides: [
      ...service.overrides,
      libraryOf([mod]),
    ]);
    addTearDown(container.dispose);
    final snapshot = ModSnapshot(
      modName: 'Ellen',
      modUid: 'u1',
      id: 's1',
      takenAt: DateTime.utc(2026, 8, 12),
      sizeBytes: 1,
      directory: Directory('/nonexistent/s1'),
    );

    final result = await writeSnapshotBack(container, mod: mod, snapshot: snapshot);

    expect(result.failure, UpdateApplyFailure.modMissing);
    expect(container.read(libraryScansProvider), 0, reason: 'no library to read again');
    expect(container.read(modWritesStartedProvider), isEmpty, reason: 'nothing was marked as being written');
    expect(service.keysDropped, isEmpty);
  });

  test('a mod that became an addon is not put back', () async {
    final temp = await TempLibrary.create(prefix: 'zzz_mod_rollback_');
    final container = testContainer(overrides: temp.overrides);
    addTearDown(container.dispose);
    final folder = temp.modFolder('RabbitFX');
    temp.write('RabbitFX', 'RabbitFX.ini', 'old');
    final saved = (await temp.snapshots.take(
            modName: 'RabbitFX',
            modUid: (await ModUid().ensure(folder))!,
            modFolder: folder,
            reason: SnapshotReason.beforeUpdate))
        .snapshot!;
    temp.write('RabbitFX', 'RabbitFX.ini', 'new');
    await recordAsAddon(container, 'RabbitFX');

    final result = await writeSnapshotBack(container, mod: container.read(modsProvider).single, snapshot: saved);

    expect(result.failure, UpdateApplyFailure.nowAddon);
    expect(temp.read('RabbitFX', 'RabbitFX.ini'), 'new');
    expect(temp.snapshotsOf('RabbitFX'), hasLength(1));
  });

  group('a mod a write left broken', () {
    late TempLibrary temp;
    late SnapshotService snapshots;
    late ProviderContainer container;
    late ModSnapshot saved;

    Future<void> broken({bool other = false, bool restoreFails = false}) async {
      temp = await TempLibrary.create(prefix: 'zzz_mod_rollback_');
      snapshots = _OneKept(temp.snapshots.rootPath, restoreFails: restoreFails);
      container = testContainer(overrides: [...temp.overrides, snapshotServiceProvider.overrideWithValue(snapshots)]);
      addTearDown(container.dispose);
      for (final name in ['Ellen Maid', 'Ellen School']) {
        temp.write(name, 'ellen.ini', 'v1');
        await temp.service.setModCharacter(name, 'ellen');
      }
      final maid = temp.modFolder('Ellen Maid');
      saved = (await snapshots.take(
              modName: 'Ellen Maid',
              modUid: (await ModUid().ensure(maid))!,
              modFolder: maid,
              reason: SnapshotReason.beforeUpdate))
          .snapshot!;
      temp.write('Ellen Maid', 'ellen.ini', 'half');
      await snapshots.markBroken(saved, maid, wasOn: true);
      if (other) await temp.service.activateMod('Ellen School');
      container.read(oneAtATimeProvider.notifier).state = {'ellen': true};
      await container.read(libraryProvider.future);
    }

    ModInfo maid() => container.read(modsProvider).singleWhere((m) => m.id == 'Ellen Maid');

    test('is on again once restored, with one version kept and no copy of the broken one', () async {
      await broken();

      final result = await writeSnapshotBack(container, mod: maid(), snapshot: saved);

      expect((result.success, result.snapshot, result.keptOff), (true, null, false));
      expect(temp.read('Ellen Maid', 'ellen.ini'), 'v1');
      expect(temp.config.activeMods, ['Ellen Maid']);
      expect([for (final s in await snapshots.listAll()) s.id], [saved.id]);
    });

    test('stays off once restored when the user turned on another mod of its character since', () async {
      await broken(other: true);

      final result = await writeSnapshotBack(container, mod: maid(), snapshot: saved);

      expect((result.success, result.keptOff), (true, true));
      expect(temp.read('Ellen Maid', 'ellen.ini'), 'v1');
      expect(temp.config.activeMods, ['Ellen School']);
    });

    test('a restore pressed again and again while it fails saves one copy, and leaves the mod off until it works', () async {
      await broken(restoreFails: true);
      // Files changed since the write broke, so the first press has something to save.
      temp.write('Ellen Maid', 'mine.ini', 'mine');
      await temp.service.activateMod('Ellen Maid');

      for (var i = 0; i < 3; i++) {
        expect((await writeSnapshotBack(container, mod: maid(), snapshot: saved)).success, isFalse);
        expect(temp.config.activeMods, isEmpty);
      }
      final kept = [for (final s in await snapshots.listAll()) s.id];
      expect(kept, hasLength(2));
      expect(kept, contains(saved.id));

      (snapshots as _OneKept).restoreFails = false;
      final result = await writeSnapshotBack(container, mod: maid(), snapshot: saved);

      expect((result.success, result.snapshot), (true, null));
      expect(temp.read('Ellen Maid', 'ellen.ini'), 'v1');
      expect(temp.config.activeMods, ['Ellen Maid']);
    });

    test('a restore that fails takes no old version away', () async {
      await broken(restoreFails: true);
      // The user changed it since, so the restore takes a copy first.
      temp.write('Ellen Maid', 'mine.ini', 'mine');

      final result = await writeSnapshotBack(container, mod: maid(), snapshot: saved);

      expect(result.success, isFalse);
      expect([for (final s in await snapshots.listAll()) s.id], contains(saved.id));
    });
  });
}

/// Keeps one version of each mod.
class _OneKept extends SnapshotService {
  _OneKept(String rootPath, {required this.restoreFails})
      : super(rootPath: rootPath, policy: const RetentionPolicy(keepPerMod: 1));

  bool restoreFails;

  @override
  Future<Object?> restoreInto(ModSnapshot snapshot, Directory modFolder) async =>
      restoreFails ? StateError('no restore') : super.restoreInto(snapshot, modFolder);
}

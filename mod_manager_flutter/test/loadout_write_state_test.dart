import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';

import 'support/held_write.dart';
import 'support/library_override.dart';
import 'support/test_container.dart';

/// What a mod being written will be when its write ends (`docs/loadouts.md` §4): a write turns the mod off and back on, so saving or applying a loadout reads it through `onAfterWrite` rather than its switch.
void main() {
  ModInfo mod(String name, {required bool active}) =>
      ModInfo(id: name, name: name, characterId: 'ellen', isActive: active);

  late ProviderContainer container;

  setUp(() {
    container = testContainer(overrides: [libraryOf([mod('a', active: true), mod('b', active: false)])]);
    addTearDown(container.dispose);
    expect(container.read(modsProvider), hasLength(2), reason: 'the library is scanned, as it is from launch');
  });

  /// Marks `a` off in the library, as the write's own turning it off does.
  ModInfo turnOffInLibrary() {
    final off = mod('a', active: false);
    container.read(libraryProvider.notifier).put([off, mod('b', active: false)]);
    return off;
  }

  test('a mod on as its write starts reads on while the write runs', () async {
    final write = holdWrite(container, 'a');
    final off = turnOffInLibrary();

    expect(onAfterWrite(container, off), isTrue);
    await write.release();
  });

  test('a mod turned off during its write reads off', () async {
    final write = holdWrite(container, 'a');
    final off = turnOffInLibrary();

    expect(turnOffDuringWrite(container, 'a'), isTrue);
    expect(onAfterWrite(container, off), isFalse);
    await write.release();
  });

  test('a mod not being written reads as it is', () {
    expect(onAfterWrite(container, mod('a', active: true)), isTrue);
    expect(onAfterWrite(container, mod('a', active: false)), isFalse);
  });

  test('a mod not in the library reads off while its write runs', () async {
    final write = holdWrite(container, 'ghost');

    expect(onAfterWrite(container, mod('ghost', active: true)), isFalse);
    await write.release();
  });

  test('two mods written at once keep separate records', () async {
    final writeA = holdWrite(container, 'a');
    final writeB = holdWrite(container, 'b');
    final aOff = mod('a', active: false);
    final bOn = mod('b', active: true);
    container.read(libraryProvider.notifier).put([aOff, bOn]);

    expect(onAfterWrite(container, aOff), isTrue);
    expect(onAfterWrite(container, bOn), isFalse);

    expect(turnOffDuringWrite(container, 'a'), isTrue);
    expect(onAfterWrite(container, aOff), isFalse);
    expect(onAfterWrite(container, bOn), isFalse, reason: "turning a off doesn't touch b's record");

    await writeA.release();
    expect(onAfterWrite(container, bOn), isFalse, reason: "a's write ending keeps b's record");
    await writeB.release();
    expect(onAfterWrite(container, bOn), isTrue);
  });

  test('the record goes when the last write ends', () async {
    final first = holdWrite(container, 'a');
    final off = turnOffInLibrary();
    final second = holdWrite(container, 'a');

    await first.release();
    expect(onAfterWrite(container, off), isTrue, reason: 'the second write still runs, and keeps what the first saw');

    await second.release();
    expect(onAfterWrite(container, off), isFalse);
    expect(onAfterWrite(container, mod('a', active: true)), isTrue);
  });
}

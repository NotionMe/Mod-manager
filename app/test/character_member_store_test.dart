import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/core/constants.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/mod_origin_seed.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/utils/zzz_characters.dart';
import 'package:path/path.dart' as p;

import 'support/temp_library.dart';

/// A mod's member as the library stores it: in the sidecar's `character_member`, read back through the scan, and
/// written by a retag, an import and automatic tagging (`docs/agent-members.md` §4, §5).
void main() {
  late TempLibrary temp;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_member_store_');
  });

  const sidecarPath = '${AppConstants.modMetadataDirName}/${AppConstants.modMetadataFileName}';

  void writeSidecar(String modName, Map<String, Object?> json) {
    temp.createMod(modName);
    temp.write(modName, sidecarPath, jsonEncode(json));
  }

  Future<String> readSidecar(String modName) async => temp.read(modName, sidecarPath)!;

  Map<String, Object?> sidecarOf(String modName) => jsonDecode(temp.read(modName, sidecarPath)!) as Map<String, Object?>;

  Future<ModInfo Function(String)> scan() async {
    final mods = await temp.service.getModsInfo();
    return (name) => mods.singleWhere((m) => m.name == name);
  }

  /// A folder outside the library to import from, holding one file.
  String incoming(String name) {
    final dir = Directory(p.join(temp.root.path, 'incoming', name))..createSync(recursive: true);
    File(p.join(dir.path, 'mod.ini')).writeAsStringSync('[TextureOverrideBody]\n');
    return dir.path;
  }

  test('a stored member the agent does not list reads as the whole agent', () async {
    writeSidecar('A', {'schema_version': 2, 'character_id': 'sunbringer', 'character_member': 'gone'});
    writeSidecar('B', {'schema_version': 2, 'character_id': 'ellen', 'character_member': 'eldreda'});
    writeSidecar('C', {'schema_version': 2, 'character_id': 'sunbringer', 'character_member': 'eldreda'});

    final modNamed = await scan();

    expect(modNamed('A').characterMember, isNull);
    expect(modNamed('A').characterId, 'sunbringer');
    expect(modNamed('B').characterMember, isNull);
    expect(modNamed('B').characterId, 'ellen');
    expect(modNamed('C').characterMember, 'eldreda');
  });

  test('moving to another agent clears the member, and moving back does not restore it', () async {
    temp.createMod('Gala');

    await temp.service.setModCharacter('Gala', 'sunbringer', member: 'eldreda');
    expect(sidecarOf('Gala')['character_member'], 'eldreda');

    await temp.service.setModCharacter('Gala', 'ellen');
    expect(sidecarOf('Gala').containsKey('character_member'), isFalse);

    await temp.service.setModCharacter('Gala', 'sunbringer');
    expect(await readSidecar('Gala'), isNot(contains('character_member')));
    expect((await scan())('Gala').characterMember, isNull);
  });

  test('the config.json mirror keeps the character only', () async {
    temp.createMod('Gala');

    await temp.service.setModCharacter('Gala', 'sunbringer', member: 'eldreda');

    expect(temp.config.modCharacterTags['Gala'], 'sunbringer');
    expect(File(p.join(temp.root.path, 'config.json')).readAsStringSync(), isNot(contains('eldreda')));
  });

  test('ModInfo equality includes the member', () {
    final mod = ModInfo(id: 'Gala', name: 'Gala', characterId: 'sunbringer', isActive: false);
    final eldreda = mod.copyWith(characterMember: 'eldreda');

    expect(mod, isNot(eldreda));
    expect(eldreda, mod.copyWith(characterMember: 'eldreda'));
    expect(eldreda.hashCode, mod.copyWith(characterMember: 'eldreda').hashCode);
    expect(eldreda.copyWith(isActive: true).characterMember, 'eldreda');
    expect(eldreda.copyWith(clearCharacterMember: true).characterMember, isNull);
  });

  test('an import told the member writes it, and recording the origin keeps it', () async {
    final dir = incoming('Gala Night');

    final result = await temp.service.importMods(
      [dir],
      knownCharacters: {dir: 'sunbringer'},
      knownMembers: {dir: 'eldreda'},
      originSeeds: {dir: const ModOriginSeed(provenance: OriginProvenance.downloaded, modId: 749518)},
    );

    expect(result.imported, ['Gala Night']);
    final sidecar = sidecarOf('Gala Night');
    expect(sidecar['character_id'], 'sunbringer');
    expect(sidecar['character_member'], 'eldreda');
    expect(sidecar['origin'], isNotNull);
  });

  test('an import told only the agent files the whole agent, whatever the name says', () async {
    final dir = incoming('Beefier Eldreda');

    await temp.service.importMods([dir], knownCharacters: {dir: 'sunbringer'});

    expect(sidecarOf('Beefier Eldreda').containsKey('character_member'), isFalse);
  });

  test('an import told nothing writes the member its name names', () async {
    final dir = incoming('Beefier Eldreda');

    final result = await temp.service.importMods([dir]);

    expect(result.autoTags, {'Beefier Eldreda': 'sunbringer'});
    expect(sidecarOf('Beefier Eldreda')['character_member'], 'eldreda');
  });

  test('a combined import told the member writes it', () async {
    final dir = incoming('body');

    await temp.service.importCombinedMod([dir], 'Gala Night', knownCharacter: 'sunbringer', knownMember: 'lindverne');

    final sidecar = sidecarOf('Gala Night');
    expect(sidecar['character_id'], 'sunbringer');
    expect(sidecar['character_member'], 'lindverne');
  });

  test('automatic tagging files a member name under the member and an agent name under the whole agent', () async {
    temp.createMod('Beefier Eldreda');
    temp.createMod('Sunbringer Gala');

    final tagged = await temp.service.autoTagAllMods();

    expect(tagged, {
      'Beefier Eldreda': (characterId: 'sunbringer', member: 'eldreda'),
      'Sunbringer Gala': (characterId: 'sunbringer', member: null),
    });
    expect(sidecarOf('Beefier Eldreda')['character_member'], 'eldreda');
    expect(sidecarOf('Sunbringer Gala')['character_id'], 'sunbringer');
    expect(sidecarOf('Sunbringer Gala').containsKey('character_member'), isFalse);
  });

  test('a mod 2.2.2 filed under Texture or Audio is unassigned, and automatic tagging files it by its name', () async {
    writeSidecar('Ellen Retexture', {'character_id': 'cat_texture'});
    writeSidecar('Quiet Steps', {'character_id': 'cat_audio'});
    final mod = await scan();
    expect(mod('Ellen Retexture').characterId, unknownCharacterId);
    expect(mod('Quiet Steps').characterId, unknownCharacterId);

    expect(await temp.service.autoTagAllMods(), {'Ellen Retexture': (characterId: 'ellen', member: null)});
    expect(sidecarOf('Ellen Retexture')['character_id'], 'ellen');
  });
}

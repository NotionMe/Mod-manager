import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

/// Made-up addons with the file names of the real ones, whose licences don't allow a copy of them here.
/// Each is a map of path to contents, for [writeAddonFolder] and [writeAddonZip].

Map<String, String> rabbitFxFiles({
  String version = '7.10',
  String censor = '0',
}) => {
  'RabbitFX.ini': [
    'namespace = RabbitFX',
    '; made up for a test, version $version',
    '',
    '[Constants]',
    'persist global \$censor = $censor',
    'global \$glow = 1.0',
    '',
    '[KeyCensor]',
    r'key = no_modifiers \',
    'type = cycle',
    r'$censor = 0,1',
    '',
  ].join('\r\n'),
  'README.txt': 'version $version',
  'DISABLED/ShaderCacheSettings.ini':
      '; made up for a test, version $version\r\n[Rendering]\r\ncache_shaders = 1',
};

Map<String, String> censorRemoverFiles({String version = '3.4'}) => {
  'README.txt': 'version $version',
  'ShaderFixes/0123456789abcdef-ps_replace.txt': 'made up, version $version',
  'ShaderFixes/fedcba9876543210-ps_replace.txt': 'made up, version $version',
};

Map<String, String> noOutlinesFiles({String version = '1'}) => {
  'README.txt': 'version $version',
  'no-outlines.ini': [
    '; made up for a test, version $version',
    'namespace = no-outlines',
    '[Constants]',
    r'global persist $enable = 1',
    '',
  ].join('\r\n'),
};

/// Writes [files] into [path], which is made when it isn't there.
Directory writeAddonFolder(String path, Map<String, String> files) {
  for (final MapEntry(:key, :value) in files.entries) {
    File(p.joinAll([path, ...key.split('/')]))
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(latin1.encode(value));
  }
  return Directory(path);
}

/// Writes [files] as a zip at [path], inside the folder [inside] when it is given.
/// RabbitFX's real archive holds one such folder, the others hold their files at the top.
File writeAddonZip(String path, Map<String, String> files, {String? inside}) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in files.entries) {
    final bytes = latin1.encode(value);
    archive.addFile(
      ArchiveFile(inside == null ? key : '$inside/$key', bytes.length, bytes),
    );
  }
  return File(path)..writeAsBytesSync(ZipEncoder().encode(archive));
}

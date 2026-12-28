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

/// [hides] is what its `$config_flags` is set to.
Map<String, String> hideUidFiles({
  String version = '3.2',
  String hides = r'$all & ~($photoName)',
}) => {
  'README.txt': 'version $version',
  'Config.ini': [
    r'namespace = HideUID\Config',
    '',
    '[Constants]',
    for (final (i, flag) in _hideUidFlags.indexed)
      'global locked \$$flag = 1 << $i',
    '',
    'global locked \$all = ${[for (final flag in _hideUidFlags) '\$$flag'].join(' | ')}',
    '',
    'global locked \$config_flags = $hides',
  ].join('\r\n'),
  ';)/!Shaders.ini': 'namespace = zHideUID\r\n',
  ';)/!Detect.ini': 'namespace = zHideUID\\Detect\r\n',
};

/// A HideUID from before version 3, where each flag is on or off and no line joins them.
Map<String, String> oldHideUidFiles() => {
  'README.txt': 'version 2.5',
  'Config.ini': [
    r'namespace = HideUID\Config',
    '',
    '[Constants]',
    for (final flag in _hideUidFlags)
      'global \$$flag = ${flag == 'photoName' ? 0 : 1}',
  ].join('\r\n'),
  ';)/!Shaders.ini': 'namespace = HideUID\r\n',
  ';)/!Detect.ini': 'namespace = HideUID\\Detect\r\n',
};

const _hideUidFlags = [
  'profile',
  'ping',
  'cornerUid',
  'photo',
  'photoName',
  'interknot',
  'ignoreGlobalDisable',
];

/// [colour] is its red, green and blue. As in the real one, some of its files have a space after the namespace.
Map<String, String> agentViewerFiles({
  String version = '3.4.1',
  (int, int, int) colour = (34, 255, 0),
  String moveSpeed = '0.3',
  String turnSpeed = '1.0',
  String toggleKey = 'CTRL VK_F5',
}) => {
  'README.txt': 'version $version',
  'Config.ini': [
    'namespace = AgentViewer',
    '',
    '[Constants]',
    r'global persist $toggleMod = 1',
    '; Larger = Faster',
    'global \$stepSizePos = $moveSpeed',
    'global \$stepSizeRot = $turnSpeed',
    'global \$red = ${colour.$1}',
    'global \$green = ${colour.$2}',
    'global \$blue = ${colour.$3}',
    '',
  ].join('\n'),
  'KeyBindings.ini':
      'namespace = AgentViewer \n[KeyToggleMod]\nkey = $toggleKey\n',
  'other/Main.ini': 'namespace = AgentViewer \n[Present]\n',
};

/// The real archive is this one file, with no folder.
Map<String, String> universalHideUiFiles({String version = '3.4.0'}) => {
  'universal_hide_ui.ini': [
    'namespace = universal-hide-ui',
    '; made up for a test, version $version',
    '[Constants]',
    r'global $toggle_mod = 0',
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
/// The real archives of RabbitFX, HideUID and Agent Viewer hold one such folder, the others hold their files at the top.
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

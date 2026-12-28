import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../utils/replace_file.dart';
import '../../utils/serial_queue.dart';
import '../../utils/state_providers.dart';
import '../log/logger.dart';

final Logger _files = Logger('fileops');

/// One change at a time, since each reads the file and writes it back.
final _edits = Provider<SerialQueue>((ref) => SerialQueue());

/// The file ZZMI keeps the saved values of every mod in.
File d3dxUserIni(String zzmiPath) => File(p.join(zzmiPath, 'd3dx_user.ini'));

/// Writes what [edit] makes of ZZMI's saved values, as text decoded from latin1, so every other byte stays.
///
/// Does nothing and answers false while the game runs, since ZZMI then writes the file itself, such as at F10.
/// Without the file there is nothing to edit, and the answer is true.
/// Throws a [FileSystemException] when the file can't be read or written.
Future<bool> editD3dxUserIni(
  ProviderContainer container,
  String zzmiPath,
  String Function(String text) edit,
) => container.read(_edits).run(() async {
  // Asked before the read: a game that closes in between has written newer values by then.
  if (await container.read(isGameRunningProvider)()) return false;
  final file = d3dxUserIni(zzmiPath);
  if (!await file.exists()) return true;
  final was = await file.readAsString(encoding: latin1);
  final next = edit(was);
  if (next == was) return true;
  await writeBytesReplacing(file, latin1.encode(next));
  _files.info('saved values changed', fields: {'file': file.path});
  return true;
});

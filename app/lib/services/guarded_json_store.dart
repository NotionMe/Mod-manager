import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show protected;
import 'package:path/path.dart' as p;

import '../utils/path_helper.dart';
import '../utils/replace_file.dart';
import '../utils/serial_queue.dart';
import 'log/logger.dart';

/// A JSON file of its own in app data, with a `schema_version`, that is never written over while it can't be read.
///
/// Reads and writes run one at a time, in the order they were called.
abstract class GuardedJsonStore<T extends Object> {
  GuardedJsonStore(this._path);

  static const int schemaVersion = 1;

  final String? _path;
  final SerialQueue _queue = SerialQueue();
  bool _lastReadUnreadable = false;

  @protected
  String get fileName;

  /// The provider a test overrides with a store over a temp directory.
  @protected
  String get providerName;

  @protected
  Logger get log;

  /// Whether a store with no path throws, as it does in tests, so none reaches the developer's own file.
  @protected
  bool get refusesDefaultPath;

  /// What a missing file reads as.
  @protected
  T get empty;

  /// The file's fields beside `schema_version`.
  @protected
  Map<String, Object?> encode(T data);

  /// Throws on anything it doesn't know, which makes the file unreadable.
  @protected
  T decode(Map<String, Object?> json);

  String get path {
    if (_path case final path?) return path;
    if (refusesDefaultPath) {
      throw StateError(
        '$runtimeType reached the real <appData>/$fileName from a test. '
        'Override it with $providerName.overrideWithValue($runtimeType(path: …)) over a temp directory.',
      );
    }
    return p.join(PathHelper.getAppDataPath(), fileName);
  }

  /// The file's contents, or the error that makes it unreadable: truncated, a value of the wrong type, or another `schema_version`.
  /// Every [write] is refused after such a read, until one succeeds.
  @protected
  Future<({T? data, Object? error})> readFile() => _queue.run(() async {
    // Outside the try, so a path refused in tests fails the read rather than reading as unreadable.
    final file = File(path);
    try {
      final data = await file.exists()
          ? _decodeChecked(jsonDecode(await file.readAsString()))
          : empty;
      _lastReadUnreadable = false;
      return (data: data, error: null);
    } on Object catch (error) {
      _lastReadUnreadable = true;
      log.warning(
        'app data file unreadable',
        error: error,
        fields: {'path': path},
      );
      return (data: null, error: error);
    }
  });

  T _decodeChecked(Object? json) {
    final root = json as Map<String, Object?>;
    final version = root['schema_version'] as int;
    if (version != schemaVersion) {
      throw FormatException(
        '$fileName has a schema_version this app does not read',
        version,
      );
    }
    return decode(root);
  }

  /// Writes [data] through [writeFileReplacing], so a write that fails part-way leaves the previous file whole.
  /// Returns false when it could not, and without writing when the last read found the file unreadable.
  Future<bool> write(T data) => _queue.run(() async {
    if (_lastReadUnreadable) {
      log.warning(
        'app data file not written, it is unreadable',
        fields: {'path': path},
      );
      return false;
    }
    final file = File(path);
    try {
      final json = {'schema_version': schemaVersion, ...encode(data)};
      await file.parent.create(recursive: true);
      await writeFileReplacing(
        file,
        const JsonEncoder.withIndent('  ').convert(json),
      );
      return true;
    } catch (error) {
      log.warning(
        'app data file not written',
        error: error,
        fields: {'path': path},
      );
      return false;
    }
  });
}

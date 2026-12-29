import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;

/// Answers the picker with [paths] without opening a window.
class FakeFilePicker extends FilePickerPlatform {
  FakeFilePicker(this.paths);

  final List<String> paths;

  /// The file types each window was opened for.
  final List<List<String>?> askedFor = [];

  /// Keeps the window open until it completes.
  Completer<void>? held;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    askedFor.add(allowedExtensions);
    await held?.future;
    return [for (final path in paths) _PickedFile(path)];
  }
}

final class _PickedFile extends PlatformFile {
  _PickedFile(String path) : uri = Uri.file(path);

  @override
  final Uri uri;

  @override
  String get name => p.basename(uri.toFilePath());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as path;

/// Asks for a folder with the desktop's own dialog, under [title]. Null when it was cancelled.
Future<String?> pickFolderPath(String title) async {
  final folder = await FilePicker.pickDirectory(dialogTitle: title);
  // A folder's Uri ends in a separator, which a configured path never does.
  return folder == null ? null : path.normalize(folder.toFilePath());
}

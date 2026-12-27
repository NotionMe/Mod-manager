import 'dart:io';

import 'package:zenith/models/gamebanana/gb_file.dart';
import 'package:zenith/models/gamebanana/gb_mod.dart';
import 'package:zenith/services/download/download_handle.dart';
import 'package:zenith/services/download/download_job.dart';
import 'package:zenith/services/download/download_progress.dart';
import 'package:zenith/services/download/download_request.dart';

/// A Browse install's job number [seq], as a test needs it, from the mod page `1000 + seq` named [subject].
///
/// A job whose file has landed carries [archive].
DownloadJob browseJob(
  int seq, {
  required String subject,
  DownloadJobState state = DownloadJobState.downloaded,
  DownloadIntent intent = DownloadIntent.install,
  String? characterId,
  bool turnOn = false,
  DownloadProgress? progress,
  int? expectedSize,
  File? archive,
}) =>
    DownloadJob(
      seq: seq,
      request: DownloadRequest(url: Uri.parse('https://gamebanana.com/dl/$seq'), expectedSize: expectedSize),
      intent: intent,
      subject: subject,
      characterId: characterId,
      turnOn: turnOn,
      file: GbFile(idRow: seq),
      mod: GbMod(idRow: 1000 + seq, name: subject),
      state: state,
      progress: progress,
      result: archive == null ? null : DownloadResult(file: archive, totalBytes: 1),
    );

import 'package:path/path.dart' as p;

import 'ini_parser_service.dart';

/// The variant folders of [folder] when it holds several mods rather than being one: no `.ini` ZZMI loads at its top,
/// and two or more subfolders that each hold one, sorted. Null when it is one mod, or cannot be read.
///
/// An install offers these in the folders question, and an update looks for its mod among them,
/// so a pack of variants is not written whole without asking.
Future<List<String>?> variantFoldersOf(String folder) async {
  final List<String> inis;
  try {
    inis = await IniParserService.listLoadedIniFiles(folder);
  } catch (_) {
    return null;
  }
  final variants = <String>{};
  for (final ini in inis) {
    final segments = p.split(p.relative(ini, from: folder));
    if (segments.length == 1) return null;
    variants.add(p.join(folder, segments.first));
  }
  return variants.length < 2 ? null : (variants.toList()..sort());
}

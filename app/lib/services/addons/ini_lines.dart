import 'dart:convert';
import 'dart:io';

/// Reads and changes single lines of an `.ini`, by the rules the loader (3DMigoto) reads it with.
///
/// The text these functions take is the file decoded as latin1, and it is encoded as latin1 again to write it.
/// Every byte is one character there, so a file in any encoding keeps all bytes but the changed ones.

/// The namespace [ini] declares, as it is written there, or null.
/// The loader only takes one from above the first `[section]`, so nothing past it is read.
///
/// Throws a [FileSystemException] when [ini] can't be read.
Future<String?> iniNamespace(File ini) async {
  String? namespace;
  final lines = latin1.decoder
      .bind(ini.openRead())
      .transform(const LineSplitter());
  await for (final line in lines) {
    final text = (line.startsWith(_byteOrderMark) ? line.substring(3) : line)
        .trim();
    if (text.startsWith('[')) break;
    namespace = _namespaceLine.firstMatch(text)?[1] ?? namespace;
  }
  return namespace;
}

/// The value [variable] has in `[Constants]`, or in another [section]. Null when there is no such line.
/// In a mod's `.ini` that is its default (`$censor`), in `d3dx_user.ini` what the game saved (`$\rabbitfx\censor`).
String? iniValue(
  String text,
  String variable, {
  String section = 'Constants',
}) => _valueOf(text, variable, section: section)?.value;

/// [text] with the value [iniValue] reads replaced by [value], or null when there is no such line.
String? withIniValue(
  String text,
  String variable,
  String value, {
  String section = 'Constants',
}) {
  final found = _valueOf(text, variable, section: section);
  if (found == null) return null;
  return text.replaceRange(
    found.start,
    found.start + found.value.length,
    value,
  );
}

/// [text] without the lines that set a variable of [namespace], as in `$\<namespace>\censor = 1`.
String withoutIniNamespace(String text, String namespace) => text.replaceAll(
  RegExp(
    '^[ \\t]*\\\$\\\\${RegExp.escape(namespace)}\\\\'
    r'[^\\=\r\n]*=[^\r\n]*(\r\n|\r|\n|$)',
    multiLine: true,
    caseSensitive: false,
  ),
  '',
);

/// UTF-8's byte-order mark, read as latin1.
const _byteOrderMark = '\u00EF\u00BB\u00BF';

final _namespaceLine = RegExp(
  r'^namespace[ \t]*=[ \t]*(.+)$',
  caseSensitive: false,
);
final _line = RegExp(r'[^\r\n]+');
final _section = RegExp(r'^[ \t]*\[([^\]]*)');

/// Only [section] counts: in a `[Key…]` section, a line of the same form lists the values its key goes through.
({int start, String value})? _valueOf(
  String text,
  String variable, {
  required String section,
}) {
  final assignment = RegExp(
    '^([ \\t]*(?:(?:global|persist|locked)[ \\t]+)*${RegExp.escape(variable)}'
    r'[ \t]*=[ \t]*)(\S(?:.*\S)?)',
    caseSensitive: false,
  );
  var inSection = false;
  for (final line in _line.allMatches(text)) {
    if (_section.firstMatch(line[0]!) case final header?) {
      inSection = header[1]!.trim().toLowerCase() == section.toLowerCase();
    } else if (inSection) {
      final match = assignment.firstMatch(line[0]!);
      if (match != null) {
        return (start: line.start + match[1]!.length, value: match[2]!);
      }
    }
  }
  return null;
}

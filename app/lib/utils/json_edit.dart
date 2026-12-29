import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;

/// [text], a JSON file, with the value at [path] replaced by [value], and every other byte as it was.
/// Null when [path] isn't there. Each step of [path] is a key of an object, so a value inside a list can't be reached.
///
/// Characters outside ASCII are written as `\u` escapes, as Python's `json.dumps` does.
String? withJsonValue(String text, List<String> path, Object? value) {
  // The key last read in each object that is still open, and null for a list.
  final at = <String?>[];
  int? start;
  var previous = '';
  for (final match in _token.allMatches(text)) {
    final token = match[0]!;
    if (previous == ':' && listEquals(at, path)) start = match.start;
    switch (token) {
      case '{' || '[':
        at.add(null);
      case '}' || ']':
        at.removeLast();
      case ':':
        at.last = jsonDecode(previous) as String;
    }
    if (start != null && at.length == path.length) {
      return text.replaceRange(start, match.end, _encoded(value));
    }
    previous = token;
  }
  return null;
}

/// A string, one of JSON's signs, or a number or word.
final _token = RegExp(r'"[^"\\]*(?:\\.[^"\\]*)*"|[{}\[\]:,]|[^\s"{}\[\]:,]+');

String _encoded(Object? value) => jsonEncode(value).replaceAllMapped(
  RegExp(r'[^\x00-\x7e]'),
  (match) => '\\u${match[0]!.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}',
);

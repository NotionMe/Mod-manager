/// The key of ReShade's menu in `ReShade.ini`, its `KeyOverlay`: `122,1,0,0` is Ctrl and F11.
///
/// The numbers are the Windows virtual-key code, and then Ctrl, Shift and Alt as 0 or 1.
/// Zenith shows and records it as a combination of `key_combo.dart`, such as `ctrl VK_F11`.
library;

import '../../key_combo.dart';
import '../ini_lines.dart';

/// F11, the key of a new install, since many keyboards have no Home.
const reShadeFirstKey = '122,0,0,0';

/// Home, the key ReShade itself takes when its settings name none.
const _reShadeOwnKey = '36,0,0,0';

/// The modifiers, in ReShade's order.
const _modifiers = ['ctrl', 'shift', 'alt'];

/// [combo] in ReShade's way, or null when ReShade can't have it, as with the Windows key.
String? reShadeKeyOf(String combo) {
  final tokens = combo.split(' ');
  final code = virtualKeyOf(tokens.removeLast());
  if (code == null || !_modifiers.toSet().containsAll(tokens)) return null;
  return [
    code,
    for (final modifier in _modifiers) tokens.contains(modifier) ? 1 : 0,
  ].join(',');
}

/// The combination that [value] stands for, or null when its key has no name.
String? comboOfReShadeKey(String value) {
  final (:code, :held) = _read(value);
  final name = keyOfVirtualKey(code);
  return name == null ? null : comboOf(name, held: held);
}

/// [value] as a combination to show, null being a file that names no key.
/// A key without a name is its number. Empty when the player cleared the key in ReShade.
String shownReShadeKey(String? value) {
  final (:code, :held) = _read(value ?? _reShadeOwnKey);
  if (code == 0) return '';
  return comboOf(keyOfVirtualKey(code) ?? '$code', held: held);
}

/// Reads [value] as ReShade does, for which a number that is missing or can't be read is 0.
({int code, Set<String> held}) _read(String value) {
  final numbers = [
    for (final part in value.split(',')) int.tryParse(part.trim()) ?? 0,
  ];
  return (
    code: numbers.first,
    held: {
      for (final (i, modifier) in _modifiers.indexed)
        if ((numbers.elementAtOrNull(i + 1) ?? 0) != 0) modifier,
    },
  );
}

/// The key that opens ReShade's menu, as [ini], the text of `ReShade.ini`, has it.
String? reShadeMenuKey(String ini) => iniValue(ini, _key, section: _section);

/// [ini] with [value] as the key that opens ReShade's menu. Every other byte stays.
/// A line or a section that is missing is added.
String withReShadeMenuKey(String ini, String value) {
  final changed = withIniValue(ini, _key, value, section: _section);
  if (changed != null) return changed;
  final eol = ini.contains(RegExp(r'(?<!\r)\n')) ? '\n' : '\r\n';
  final line = '$_key=$value$eol';
  final header = _header.firstMatch(ini);
  if (header == null) {
    final open = ini.isNotEmpty && !ini.endsWith('\n');
    return '$ini${open ? eol : ''}[$_section]$eol$line';
  }
  final ended = header[0]!.endsWith('\n');
  return ini.replaceRange(header.end, header.end, '${ended ? '' : eol}$line');
}

const _section = 'INPUT';
const _key = 'KeyOverlay';

/// The line that starts [_section], with its ending.
final _header = RegExp(
  '^[ \\t]*\\[[ \\t]*$_section[ \\t]*\\][^\\r\\n]*(?:\\r?\\n)?',
  multiLine: true,
  caseSensitive: false,
);

import 'package:flutter/services.dart';

/// Key combinations as a mod's `.ini` spells them (`docs/key-editing.md` §3): modifier tokens, then the key, such as
/// `ctrl alt VK_F1` or `shift 4`.

/// The 3DMigoto name for a modifier, in the order a combination writes them.
const List<String> _modifierOrder = ['ctrl', 'alt', 'shift', 'windows'];

/// What 3DMigoto accepts for each modifier, so `no_control` is read as `no_ctrl`.
const Map<String, String> _modifierAliases = {
  'ctrl': 'ctrl',
  'control': 'ctrl',
  'alt': 'alt',
  'shift': 'shift',
  'windows': 'windows',
  'win': 'windows',
};

/// The names 3DMigoto knows for keys that are not letters or digits, by what Flutter calls them.
final Map<LogicalKeyboardKey, String> _namedKeys = {
  for (var i = 0; i < 24; i++) _functionKeys[i]: 'VK_F${i + 1}',
  LogicalKeyboardKey.arrowUp: 'VK_UP',
  LogicalKeyboardKey.arrowDown: 'VK_DOWN',
  LogicalKeyboardKey.arrowLeft: 'VK_LEFT',
  LogicalKeyboardKey.arrowRight: 'VK_RIGHT',
  LogicalKeyboardKey.numpad0: 'VK_NUMPAD0',
  LogicalKeyboardKey.numpad1: 'VK_NUMPAD1',
  LogicalKeyboardKey.numpad2: 'VK_NUMPAD2',
  LogicalKeyboardKey.numpad3: 'VK_NUMPAD3',
  LogicalKeyboardKey.numpad4: 'VK_NUMPAD4',
  LogicalKeyboardKey.numpad5: 'VK_NUMPAD5',
  LogicalKeyboardKey.numpad6: 'VK_NUMPAD6',
  LogicalKeyboardKey.numpad7: 'VK_NUMPAD7',
  LogicalKeyboardKey.numpad8: 'VK_NUMPAD8',
  LogicalKeyboardKey.numpad9: 'VK_NUMPAD9',
  LogicalKeyboardKey.numpadMultiply: 'VK_MULTIPLY',
  LogicalKeyboardKey.numpadAdd: 'VK_ADD',
  LogicalKeyboardKey.numpadSubtract: 'VK_SUBTRACT',
  LogicalKeyboardKey.numpadDecimal: 'VK_DECIMAL',
  LogicalKeyboardKey.numpadDivide: 'VK_DIVIDE',
  LogicalKeyboardKey.numpadEnter: 'VK_RETURN',
  LogicalKeyboardKey.space: 'VK_SPACE',
  LogicalKeyboardKey.enter: 'VK_RETURN',
  LogicalKeyboardKey.tab: 'VK_TAB',
  LogicalKeyboardKey.backspace: 'VK_BACK',
  LogicalKeyboardKey.delete: 'VK_DELETE',
  LogicalKeyboardKey.insert: 'VK_INSERT',
  LogicalKeyboardKey.home: 'VK_HOME',
  LogicalKeyboardKey.end: 'VK_END',
  LogicalKeyboardKey.pageUp: 'VK_PRIOR',
  LogicalKeyboardKey.pageDown: 'VK_NEXT',
  LogicalKeyboardKey.capsLock: 'VK_CAPITAL',
  LogicalKeyboardKey.numLock: 'VK_NUMLOCK',
  LogicalKeyboardKey.scrollLock: 'VK_SCROLL',
  LogicalKeyboardKey.pause: 'VK_PAUSE',
  LogicalKeyboardKey.printScreen: 'VK_SNAPSHOT',
  LogicalKeyboardKey.semicolon: 'VK_OEM_1',
  LogicalKeyboardKey.equal: 'VK_OEM_PLUS',
  LogicalKeyboardKey.comma: 'VK_OEM_COMMA',
  LogicalKeyboardKey.minus: 'VK_OEM_MINUS',
  LogicalKeyboardKey.period: 'VK_OEM_PERIOD',
  LogicalKeyboardKey.slash: 'VK_OEM_2',
  LogicalKeyboardKey.backquote: 'VK_OEM_3',
  LogicalKeyboardKey.bracketLeft: 'VK_OEM_4',
  LogicalKeyboardKey.backslash: 'VK_OEM_5',
  LogicalKeyboardKey.bracketRight: 'VK_OEM_6',
  LogicalKeyboardKey.quote: 'VK_OEM_7',
};

final List<LogicalKeyboardKey> _functionKeys = [
  LogicalKeyboardKey.f1,
  LogicalKeyboardKey.f2,
  LogicalKeyboardKey.f3,
  LogicalKeyboardKey.f4,
  LogicalKeyboardKey.f5,
  LogicalKeyboardKey.f6,
  LogicalKeyboardKey.f7,
  LogicalKeyboardKey.f8,
  LogicalKeyboardKey.f9,
  LogicalKeyboardKey.f10,
  LogicalKeyboardKey.f11,
  LogicalKeyboardKey.f12,
  LogicalKeyboardKey.f13,
  LogicalKeyboardKey.f14,
  LogicalKeyboardKey.f15,
  LogicalKeyboardKey.f16,
  LogicalKeyboardKey.f17,
  LogicalKeyboardKey.f18,
  LogicalKeyboardKey.f19,
  LogicalKeyboardKey.f20,
  LogicalKeyboardKey.f21,
  LogicalKeyboardKey.f22,
  LogicalKeyboardKey.f23,
  LogicalKeyboardKey.f24,
];

const List<PhysicalKeyboardKey> _letterKeys = [
  PhysicalKeyboardKey.keyA,
  PhysicalKeyboardKey.keyB,
  PhysicalKeyboardKey.keyC,
  PhysicalKeyboardKey.keyD,
  PhysicalKeyboardKey.keyE,
  PhysicalKeyboardKey.keyF,
  PhysicalKeyboardKey.keyG,
  PhysicalKeyboardKey.keyH,
  PhysicalKeyboardKey.keyI,
  PhysicalKeyboardKey.keyJ,
  PhysicalKeyboardKey.keyK,
  PhysicalKeyboardKey.keyL,
  PhysicalKeyboardKey.keyM,
  PhysicalKeyboardKey.keyN,
  PhysicalKeyboardKey.keyO,
  PhysicalKeyboardKey.keyP,
  PhysicalKeyboardKey.keyQ,
  PhysicalKeyboardKey.keyR,
  PhysicalKeyboardKey.keyS,
  PhysicalKeyboardKey.keyT,
  PhysicalKeyboardKey.keyU,
  PhysicalKeyboardKey.keyV,
  PhysicalKeyboardKey.keyW,
  PhysicalKeyboardKey.keyX,
  PhysicalKeyboardKey.keyY,
  PhysicalKeyboardKey.keyZ,
];

/// The keys that carry a letter, digit or punctuation mark, by position. A logical key that is none of those names
/// (the shifted character with Shift held, a Cyrillic letter on a Ukrainian layout) is answered by where the key is:
/// the game's virtual-key code for a letter is the Latin letter at that position, whatever layout is active.
final Map<PhysicalKeyboardKey, String> _positionKeys = {
  for (final (i, key) in _letterKeys.indexed) key: String.fromCharCode(0x61 + i),
  PhysicalKeyboardKey.digit0: '0',
  PhysicalKeyboardKey.digit1: '1',
  PhysicalKeyboardKey.digit2: '2',
  PhysicalKeyboardKey.digit3: '3',
  PhysicalKeyboardKey.digit4: '4',
  PhysicalKeyboardKey.digit5: '5',
  PhysicalKeyboardKey.digit6: '6',
  PhysicalKeyboardKey.digit7: '7',
  PhysicalKeyboardKey.digit8: '8',
  PhysicalKeyboardKey.digit9: '9',
  PhysicalKeyboardKey.semicolon: 'VK_OEM_1',
  PhysicalKeyboardKey.equal: 'VK_OEM_PLUS',
  PhysicalKeyboardKey.comma: 'VK_OEM_COMMA',
  PhysicalKeyboardKey.minus: 'VK_OEM_MINUS',
  PhysicalKeyboardKey.period: 'VK_OEM_PERIOD',
  PhysicalKeyboardKey.slash: 'VK_OEM_2',
  PhysicalKeyboardKey.backquote: 'VK_OEM_3',
  PhysicalKeyboardKey.bracketLeft: 'VK_OEM_4',
  PhysicalKeyboardKey.backslash: 'VK_OEM_5',
  PhysicalKeyboardKey.bracketRight: 'VK_OEM_6',
  PhysicalKeyboardKey.quote: 'VK_OEM_7',
};

/// The Windows virtual-key codes of the names above. A letter's or digit's is that of its capital.
const Map<String, int> _virtualKeys = {
  'VK_BACK': 0x08,
  'VK_TAB': 0x09,
  'VK_RETURN': 0x0D,
  'VK_PAUSE': 0x13,
  'VK_CAPITAL': 0x14,
  'VK_SPACE': 0x20,
  'VK_PRIOR': 0x21,
  'VK_NEXT': 0x22,
  'VK_END': 0x23,
  'VK_HOME': 0x24,
  'VK_LEFT': 0x25,
  'VK_UP': 0x26,
  'VK_RIGHT': 0x27,
  'VK_DOWN': 0x28,
  'VK_SNAPSHOT': 0x2C,
  'VK_INSERT': 0x2D,
  'VK_DELETE': 0x2E,
  'VK_MULTIPLY': 0x6A,
  'VK_ADD': 0x6B,
  'VK_SUBTRACT': 0x6D,
  'VK_DECIMAL': 0x6E,
  'VK_DIVIDE': 0x6F,
  'VK_NUMLOCK': 0x90,
  'VK_SCROLL': 0x91,
  'VK_OEM_1': 0xBA,
  'VK_OEM_PLUS': 0xBB,
  'VK_OEM_COMMA': 0xBC,
  'VK_OEM_MINUS': 0xBD,
  'VK_OEM_PERIOD': 0xBE,
  'VK_OEM_2': 0xBF,
  'VK_OEM_3': 0xC0,
  'VK_OEM_4': 0xDB,
  'VK_OEM_5': 0xDC,
  'VK_OEM_6': 0xDD,
  'VK_OEM_7': 0xDE,
};

final Map<String, int> _codeOfKey = {
  ..._virtualKeys,
  for (var i = 0; i < 10; i++) '$i': 0x30 + i,
  for (var i = 0; i < 26; i++) String.fromCharCode(0x61 + i): 0x41 + i,
  for (var i = 0; i < 10; i++) 'VK_NUMPAD$i': 0x60 + i,
  for (var i = 0; i < 24; i++) 'VK_F${i + 1}': 0x70 + i,
};

final Map<int, String> _keyOfCode = {for (final MapEntry(:key, :value) in _codeOfKey.entries) value: key};

/// The Windows virtual-key code of the key that [iniKeyName] calls [name], or null when it gives no such name.
int? virtualKeyOf(String name) => _codeOfKey[name];

/// What [iniKeyName] calls the key with the Windows virtual-key code [code], or null when it has no name for it.
String? keyOfVirtualKey(int code) => _keyOfCode[code];

final Set<LogicalKeyboardKey> _modifierKeys = {
  LogicalKeyboardKey.control,
  LogicalKeyboardKey.controlLeft,
  LogicalKeyboardKey.controlRight,
  LogicalKeyboardKey.alt,
  LogicalKeyboardKey.altLeft,
  LogicalKeyboardKey.altRight,
  LogicalKeyboardKey.shift,
  LogicalKeyboardKey.shiftLeft,
  LogicalKeyboardKey.shiftRight,
  LogicalKeyboardKey.meta,
  LogicalKeyboardKey.metaLeft,
  LogicalKeyboardKey.metaRight,
  LogicalKeyboardKey.altGraph,
};

/// Whether [key] is a modifier, which records nothing on its own.
bool isModifierKey(LogicalKeyboardKey key) => _modifierKeys.contains(key);

/// The name 3DMigoto knows [key] by, or null when it has none the app writes. [physical] is looked at only for a
/// letter, digit or punctuation key whose logical key is not one (Shift held, or a non-Latin layout).
String? iniKeyName(LogicalKeyboardKey key, {PhysicalKeyboardKey? physical}) {
  final id = key.keyId;
  // Letters and digits are their own character, in lower case.
  if (id >= 0x30 && id <= 0x39 || id >= 0x61 && id <= 0x7a) return String.fromCharCode(id);
  if (id >= 0x41 && id <= 0x5a) return String.fromCharCode(id + 0x20);
  return _namedKeys[key] ?? (physical == null ? null : _positionKeys[physical]);
}

/// The combination to write when [key] goes down with the given modifiers held, or null when the key has no name.
///
/// [previous] is the value being replaced. Its `no_` tokens say which modifier must not be held and cannot be
/// recorded, so they stay, except where the new combination holds that modifier.
String? recordCombo({
  required LogicalKeyboardKey key,
  PhysicalKeyboardKey? physical,
  bool ctrl = false,
  bool alt = false,
  bool shift = false,
  bool windows = false,
  String? previous,
}) {
  final name = iniKeyName(key, physical: physical);
  if (name == null) return null;
  final held = <String>{if (ctrl) 'ctrl', if (alt) 'alt', if (shift) 'shift', if (windows) 'windows'};
  final kept = <String>[];
  for (final token in (previous ?? '').split(RegExp(r'\s+'))) {
    final lower = token.toLowerCase();
    if (!lower.startsWith('no_')) continue;
    final modifier = lower.substring(3);
    if (modifier == 'modifiers') {
      if (held.isEmpty) kept.add(token);
    } else if (!held.contains(_modifierAliases[modifier])) {
      kept.add(token);
    }
  }
  return comboOf(name, held: held, kept: kept);
}

/// The combination of the key [name] with the modifiers [held], and the `no_` tokens [kept].
String comboOf(String name, {required Set<String> held, List<String> kept = const []}) => [
  for (final m in _modifierOrder)
    if (held.contains(m)) m,
  ...kept,
  name,
].join(' ');

/// [raw] reduced to what makes two spellings the same combination: lower case, no `VK_`, modifier aliases folded,
/// tokens in a fixed order.
String normalizeCombo(String raw) {
  final tokens = <String>[];
  for (final token in raw.split(RegExp(r'\s+'))) {
    if (token.isEmpty) continue;
    var lower = token.toLowerCase();
    if (lower.startsWith('vk_')) lower = lower.substring(3);
    if (lower.startsWith('no_')) {
      lower = 'no_${_modifierAliases[lower.substring(3)] ?? lower.substring(3)}';
    } else {
      lower = _modifierAliases[lower] ?? lower;
    }
    tokens.add(lower);
  }
  return (tokens..sort()).join(' ');
}

/// Whether [a] and [b] are the same combination, however they are spelled.
bool sameCombo(String a, String b) => normalizeCombo(a) == normalizeCombo(b);

/// The keycaps for a combination: a key by what is printed on it, a controller button by its pad name, and any other
/// token without `VK_` and with a capital.
/// The `no_` tokens are left out, since they name a key that must not be held (a modifier or a controller button).
/// [t] looks up a mouse button's name, the only one that is translated.
List<String> keyCaps(String raw, String Function(String key) t) => [
  for (final token in raw.split(RegExp(r'\s+')))
    if (token.isNotEmpty && !token.toLowerCase().startsWith('no_')) _keycap(token, t),
];

/// 3DMigoto's controller buttons, `XB_` or `XB1_` to `XB4_` for one controller, by what the pad prints on them.
const _padButtons = {
  'a': 'A',
  'b': 'B',
  'x': 'X',
  'y': 'Y',
  'left_thumb': 'LS',
  'right_thumb': 'RS',
  'left_shoulder': 'LB',
  'right_shoulder': 'RB',
  'left_trigger': 'LT',
  'right_trigger': 'RT',
  'dpad_up': 'D-pad ↑',
  'dpad_down': 'D-pad ↓',
  'dpad_left': 'D-pad ←',
  'dpad_right': 'D-pad →',
  'start': 'Start',
  'back': 'Back',
  'guide': 'Guide',
};

/// Keys whose 3DMigoto name isn't what the keyboard says, without `VK_`. Punctuation is that of a US keyboard.
const _printedKeys = {
  'up': 'Up',
  'down': 'Down',
  'left': 'Left',
  'right': 'Right',
  'home': 'Home',
  'end': 'End',
  'prior': 'Page Up',
  'next': 'Page Down',
  'insert': 'Insert',
  'delete': 'Delete',
  'back': 'Backspace',
  'return': 'Enter',
  'escape': 'Esc',
  'space': 'Space',
  'tab': 'Tab',
  'capital': 'Caps Lock',
  'numlock': 'Num Lock',
  'scroll': 'Scroll Lock',
  'pause': 'Pause',
  'snapshot': 'Print Screen',
  'control': 'Ctrl',
  'menu': 'Alt',
  'shift': 'Shift',
  'multiply': 'Num *',
  'add': 'Num +',
  'subtract': 'Num -',
  // As characters these are the numpad's too, and the other punctuation is the main keys'.
  '*': 'Num *',
  '+': 'Num +',
  '-': 'Num -',
  'decimal': 'Num .',
  'divide': 'Num /',
  'oem_1': ';',
  'oem_plus': '=',
  'oem_comma': ',',
  'oem_minus': '-',
  'oem_period': '.',
  'oem_2': '/',
  'oem_3': '`',
  'oem_4': '[',
  'oem_5': r'\',
  'oem_6': ']',
  'oem_7': "'",
};

const _mouseButtons = {
  'lbutton': 'common.mouse.left',
  'rbutton': 'common.mouse.right',
  'mbutton': 'common.mouse.middle',
  'xbutton1': 'common.mouse.fourth',
  'xbutton2': 'common.mouse.fifth',
};

final _numpadToken = RegExp(r'^numpad(\d)$');

final _padToken = RegExp(r'^xb[1-4]?_(.+)$');

String _keycap(String token, String Function(String key) t) {
  final lower = token.toLowerCase();
  final button = _padButtons[_padToken.firstMatch(lower)?.group(1)];
  if (button != null) return button;
  final bare = lower.startsWith('vk_') ? token.substring(3) : token;
  final name = bare.toLowerCase();
  final digit = _numpadToken.firstMatch(name)?.group(1);
  if (digit != null) return 'Num $digit';
  if (_mouseButtons[name] case final key?) return t(key);
  return _printedKeys[name] ?? _cap(bare);
}

String _cap(String token) => token.length == 1 ? token.toUpperCase() : '${token[0].toUpperCase()}${token.substring(1)}';

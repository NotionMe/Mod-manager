import 'package:flutter/foundation.dart' show setEquals;

import '../../models/addon.dart';
import 'ini_lines.dart';

/// The settings HideUID and Agent Viewer keep in their own `Config.ini`.
///
/// All of this works on the file decoded as latin1, as `ini_lines.dart` does, and is null when a line it needs isn't there or can't be read.

/// What HideUID hides, worked out from `$config_flags` in its [config].
/// HideUID's page tells players to write that line themselves, so it is calculated and not compared with the ways Zenith writes it.
Set<HideUidPart>? hiddenParts(String config) {
  final flags = _Flags(config);
  final hidden = flags.valueOf(_configFlags);
  if (hidden == null) return null;
  final parts = <HideUidPart>{};
  for (final part in HideUidPart.values) {
    final flag = flags.valueOf('\$${part.variable}');
    if (flag == null) return null;
    if (hidden & flag != 0) parts.add(part);
  }
  return parts;
}

/// [config] with HideUID hiding [hides], and unchanged when it already does.
String? withHiddenParts(String config, Set<HideUidPart> hides) {
  final now = hiddenParts(config);
  if (now == null) return null;
  if (setEquals(now, hides)) return config;
  final shown = [
    for (final part in HideUidPart.values)
      if (!hides.contains(part)) '\$${part.variable}',
  ];
  final written = withIniValue(
    config,
    _configFlags,
    shown.isEmpty ? r'$all' : '\$all & ~(${shown.join(' | ')})',
  )!;
  // `$all` is a line of the file as well, and may be missing or say something else.
  return setEquals(hiddenParts(written), hides) ? written : null;
}

/// Agent Viewer's green screen colour, as 0xRRGGBB, and its speeds.
({int greenScreen, double moveSpeed, double turnSpeed})? viewerSettings(
  String config,
) {
  var greenScreen = 0;
  for (final variable in _channels) {
    final channel = _numberOf(config, variable);
    if (channel == null) return null;
    greenScreen = greenScreen << 8 | channel.round().clamp(0, 255);
  }
  final moveSpeed = _numberOf(config, _moveSpeed);
  final turnSpeed = _numberOf(config, _turnSpeed);
  if (moveSpeed == null || turnSpeed == null) return null;
  return (greenScreen: greenScreen, moveSpeed: moveSpeed, turnSpeed: turnSpeed);
}

/// [config] with these settings of Agent Viewer. A value that is already right stays as it is written.
String? withViewerSettings(
  String config, {
  required int greenScreen,
  required double moveSpeed,
  required double turnSpeed,
}) {
  final now = viewerSettings(config);
  if (now == null) return null;
  var text = config;
  for (final (i, variable) in _channels.indexed) {
    final shift = 16 - 8 * i;
    final channel = greenScreen >> shift & 0xFF;
    if (channel != now.greenScreen >> shift & 0xFF) {
      text = withIniValue(text, variable, '$channel')!;
    }
  }
  for (final (variable, was, speed) in [
    (_moveSpeed, now.moveSpeed, moveSpeed),
    (_turnSpeed, now.turnSpeed, turnSpeed),
  ]) {
    final written = _written(speed);
    if (speed != was && double.parse(written) != was) {
      text = withIniValue(text, variable, written)!;
    }
  }
  return text;
}

const _configFlags = r'$config_flags';
const _channels = [r'$red', r'$green', r'$blue'];
const _moveSpeed = r'$stepSizePos';
const _turnSpeed = r'$stepSizeRot';

double? _numberOf(String config, String variable) {
  final number = double.tryParse(iniValue(config, variable) ?? '');
  return number != null && number.isFinite ? number : null;
}

/// At most three decimals, with no zeros at the end.
String _written(double number) =>
    number.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');

/// Works out the whole numbers that HideUID's flags are made of.
/// It knows numbers, names of `[Constants]`, brackets, and `~`, `<<`, `&` and `|`, which bind in that order.
class _Flags {
  _Flags(this._config);

  final String _config;

  /// The names being worked out, so one that is made of itself ends.
  final _open = <String>{};

  static final _token = RegExp(r'\s*(<<|[~&|()]|\$\w+|\d+|\S)');

  int? valueOf(String variable) {
    final name = variable.toLowerCase();
    final text = iniValue(_config, name);
    if (text == null || !_open.add(name)) return null;
    final tokens = [for (final token in _token.allMatches(text)) token[1]!];
    // Read from the end, so the next token is the last of the list.
    final rest = tokens.reversed.toList();
    final value = _binary(rest, 0);
    _open.remove(name);
    return rest.isEmpty ? value : null;
  }

  /// From the loosest to the tightest.
  static const _operators = ['|', '&', '<<'];

  int? _binary(List<String> rest, int level) {
    if (level == _operators.length) return _single(rest);
    var left = _binary(rest, level + 1);
    while (left != null && rest.isNotEmpty && rest.last == _operators[level]) {
      final operator = rest.removeLast();
      final right = _binary(rest, level + 1);
      if (right == null) return null;
      left = switch (operator) {
        '|' => left | right,
        '&' => left & right,
        _ => right < 0 ? null : left << right,
      };
    }
    return left;
  }

  int? _single(List<String> rest) {
    if (rest.isEmpty) return null;
    final token = rest.removeLast();
    if (token == '~') {
      final value = _single(rest);
      return value == null ? null : ~value;
    }
    if (token == '(') {
      final value = _binary(rest, 0);
      return rest.isNotEmpty && rest.removeLast() == ')' ? value : null;
    }
    return token.startsWith(r'$') ? valueOf(token) : int.tryParse(token);
  }
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/services/addons/addon_config_ini.dart';

/// The settings HideUID and Agent Viewer keep in their own `Config.ini`: reading them, and changing nothing else.
void main() {
  const all = {...HideUidPart.values};
  final allButPhotoName = all.difference({HideUidPart.photoName});

  group('HideUID', () {
    const flags = [
      r'global locked $profile = 1 << 0',
      r'global locked $ping = 1 << 1',
      r'global locked $cornerUid = 1 << 2',
      r'global locked $photo = 1 << 3',
      r'global locked $photoName = 1 << 4',
      r'global locked $interknot = 1 << 5',
      r'global locked $ignoreGlobalDisable = 1 << 6',
    ];

    /// A config with `\r\n`, and with [value] as `$config_flags`, or without that line.
    String config(String? value, {List<String> flags = flags}) => [
      r'namespace = HideUID\Config',
      '',
      '[Constants]',
      '; which parts there are',
      ...flags,
      r'global locked $all = $profile | $ping | $cornerUid | $photo | $photoName | $interknot | $ignoreGlobalDisable',
      '',
      if (value != null) 'global locked \$config_flags = $value',
      '; the end',
    ].join('\r\n');

    for (final (value, hidden) in [
      (r'$all & ~($photoName)', allButPhotoName),
      (r'$all', all),
      (
        r'$all & ~($photoName | $ping)',
        all.difference({HideUidPart.photoName, HideUidPart.network}),
      ),
      (r'$profile | $ping', {HideUidPart.profile, HideUidPart.network}),
      ('0', <HideUidPart>{}),
      // `&` binds tighter than `|`, `<<` tighter than `&`, and `~` tightest.
      (r'$ping | $all & $photo', {HideUidPart.network, HideUidPart.photo}),
      (r'$cornerUid & 1 << 2', {HideUidPart.corner}),
      (
        r'~$photoName&$ALL&~$ping',
        all.difference({HideUidPart.photoName, HideUidPart.network}),
      ),
    ]) {
      test('$value hides ${hidden.map((part) => part.name)}', () {
        expect(hiddenParts(config(value)), hidden);
      });
    }

    for (final value in [
      r'$all & ~($nothing)',
      r'$all &',
      r'$config_flags | $ping',
      r'($all',
      r'$all $ping',
      r'$all + 1',
      '1 << ~0',
    ]) {
      test('$value can not be read, nor changed', () {
        expect(hiddenParts(config(value)), isNull);
        expect(withHiddenParts(config(value), all), isNull);
      });
    }

    test('a file without the line that joins the flags has no parts', () {
      expect(hiddenParts(config(null)), isNull);
      expect(withHiddenParts(config(null), all), isNull);
    });

    test('a file that lacks one flag has no parts', () {
      final text = config(
        r'$ping',
        flags: [
          for (final flag in flags)
            if (!flag.contains('interknot')) flag,
        ],
      );
      expect(hiddenParts(text), isNull);
      expect(withHiddenParts(text, all), isNull);
    });

    test('a file of the older shape has no parts', () {
      final text = [
        '[Constants]',
        for (final part in HideUidPart.values) 'global \$${part.variable} = 1',
      ].join('\r\n');
      expect(hiddenParts(text), isNull);
      expect(withHiddenParts(text, all), isNull);
    });

    test('nothing is written when \$all does not hold every part', () {
      final text = config(r'$ping')
          .replaceFirst(r'$all = $profile | ', r'$all = ');
      expect(hiddenParts(text), {HideUidPart.network});
      expect(withHiddenParts(text, all), isNull);
    });

    for (final (hides, value) in [
      (all, r'$all'),
      (all.difference({HideUidPart.corner}), r'$all & ~($cornerUid)'),
      (
        all.difference({HideUidPart.interKnot, HideUidPart.network}),
        r'$all & ~($ping | $interknot)',
      ),
      (
        <HideUidPart>{},
        r'$all & ~($profile | $ping | $cornerUid | $photo | $photoName | $interknot | $ignoreGlobalDisable)',
      ),
    ]) {
      test('hiding ${hides.map((part) => part.name)} changes one value', () {
        final written = withHiddenParts(config(r'$profile | $ping'), hides);
        expect(written, config(value));
        expect(hiddenParts(written!), hides);
      });
    }

    for (final (value, hides) in [
      (r'$ping|$profile', {HideUidPart.profile, HideUidPart.network}),
      (r'$all & ~($photoName | 0)', allButPhotoName),
    ]) {
      test('$value stays as it is written when it already hides that', () {
        expect(withHiddenParts(config(value), hides), config(value));
      });
    }
  });

  group('Agent Viewer', () {
    String config({
      String red = '34',
      String? green = '255',
      String blue = '0',
      String move = '0.30',
      String turn = '1.0',
    }) => [
      'namespace = AgentViewer',
      '[Constants]',
      r'global persist $toggleMod = 1',
      '; speeds \u00E9',
      'global \$stepSizePos = $move',
      'global \$stepSizeRot = $turn',
      'global \$red = $red',
      if (green != null) 'global \$green =  $green ',
      'global \$blue = $blue',
      '[KeyColour]',
      r'$red = 0, 255',
      '',
    ].join('\n');

    test('its colour and speeds are read', () {
      expect(viewerSettings(config()), (
        greenScreen: 0x22FF00,
        moveSpeed: 0.3,
        turnSpeed: 1.0,
      ));
    });

    test('a colour is rounded and kept within 0 and 255', () {
      final read = viewerSettings(
        config(red: '33.6', green: '300', blue: '-4'),
      );
      expect(read!.greenScreen, 0x22FF00);
    });

    for (final (what, text) in [
      ('without one of the values', config(green: null)),
      ('with a colour that is no number', config(red: 'red')),
      ('with an endless colour', config(blue: 'Infinity')),
      ('with a speed that is no number', config(move: r'$fast')),
      ('with an empty speed', config(turn: '')),
    ]) {
      test('a file $what has no settings', () {
        expect(viewerSettings(text), isNull);
        expect(
          withViewerSettings(text, greenScreen: 0, moveSpeed: 1, turnSpeed: 1),
          isNull,
        );
      });
    }

    test('a change touches only the values that differ', () {
      final text = config();
      final written = withViewerSettings(
        text,
        greenScreen: 0x22AAFF,
        moveSpeed: 0.3,
        turnSpeed: 1.5,
      );
      expect(written, config(green: '170', blue: '255', turn: '1.5'));
      expect(latin1.encode(written!), contains(0xE9));
    });

    test('a value that is right stays as it is written', () {
      final text = config(red: '33.6', move: '0.12345', turn: '0.450');
      expect(
        withViewerSettings(
          text,
          greenScreen: 0x22FF00,
          moveSpeed: 0.12345,
          turnSpeed: 0.3 * 1.5,
        ),
        text,
      );
    });

    for (final (speed, value) in [
      (0.3 * 1.5, '0.45'),
      (1.0, '1'),
      (0.075, '0.075'),
      (10.0, '10'),
      (1 / 3, '0.333'),
    ]) {
      test('a speed of $speed is written as $value', () {
        expect(
          withViewerSettings(
            config(move: '7'),
            greenScreen: 0x22FF00,
            moveSpeed: speed,
            turnSpeed: 1,
          ),
          config(move: value),
        );
      });
    }
  });

  test('settings with the same choices are equal', () {
    const settings = AddonSettings(
      hides: {HideUidPart.corner, HideUidPart.photo},
    );
    final same = const AddonSettings().copyWith(
      hides: {HideUidPart.photo, HideUidPart.corner},
    );
    expect(same, settings);
    expect(same.hashCode, settings.hashCode);
    for (final other in [
      settings.copyWith(shaderCache: false),
      settings.copyWith(noOutlines: true),
      settings.copyWith(hides: {HideUidPart.corner}),
      settings.copyWith(greenScreen: 0x0000FF),
      settings.copyWith(moveSpeed: 0.6),
      settings.copyWith(turnSpeed: 0.6),
    ]) {
      expect(other, isNot(settings));
    }
  });
}

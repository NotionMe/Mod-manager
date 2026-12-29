import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'stage.dart';

/// Films the stage frame by frame, at twice its size, with a scripted mouse and camera.
///
/// The picture goes to `<name>.mkv` without loss.
/// Where the mouse and the camera are goes to `<name>.json`, for `design/tools/films/compose.py` to draw.
class Film {
  Film._(this.stage, this.name, this._mouse, this._encoder, this._at);

  static const fps = 20;

  final Stage stage;
  final String name;
  final TestGesture _mouse;
  final Process _encoder;
  Offset _at;
  final _frames = <Map<String, Object?>>[];
  bool _pressed = false;
  Map<String, Object?> _camera = {'x': 700, 'y': 450, 'zoom': 1};

  /// Starts filming, with the mouse at [mouse].
  static Future<Film> start(Stage stage, String name, {required Offset mouse}) async {
    final gesture = await stage.tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: mouse);
    final encoder = (await stage.tester.runAsync(
      () => Process.start('ffmpeg', [
        ...'-y -loglevel error -f rawvideo -pix_fmt rgba -s 2800x1800 -r $fps -i - -c:v libx264rgb -qp 0'.split(' '),
        ...'-preset ultrafast ${stage.out.path}/$name.mkv'.split(' '),
      ]),
    ))!;
    return Film._(stage, name, gesture, encoder, mouse);
  }

  Future<void> _frame() async {
    final tester = stage.tester;
    await tester.pump(const Duration(milliseconds: 1000 ~/ fps));
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    await tester.runAsync(() async {
      final image = await layer.toImage(Offset.zero & Stage.size, pixelRatio: 2);
      final data = await image.toByteData();
      image.dispose();
      _encoder.stdin.add(data!.buffer.asUint8List());
      await _encoder.stdin.flush();
    });
    _frames.add({'x': _at.dx, 'y': _at.dy, 'down': _pressed, 'camera': _camera});
  }

  /// Films [seconds] with the mouse still.
  Future<void> hold(double seconds) async {
    for (var i = 0; i < seconds * fps; i++) {
      await _frame();
    }
  }

  /// Films until [ready]. Files and the network get [rounds] turns before each frame, so more turns make the film shorter.
  Future<void> holdUntil(bool Function() ready, {int rounds = 40}) async {
    for (var i = 0; !ready(); i++) {
      if (i > 400) {
        await stage.shoot('stuck');
        throw StateError('Filmed too long');
      }
      for (var round = 0; round < rounds; round++) {
        await stage.tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
        await stage.tester.pump(Duration.zero);
      }
      await _frame();
    }
  }

  /// Where the camera goes from here on. The film eases there.
  void look(Offset at, double zoom) => _camera = {'x': at.dx, 'y': at.dy, 'zoom': zoom};
  void lookAtAll() => look(const Offset(700, 450), 1);

  /// Moves the mouse to the middle of [target]. [beside] shifts it, so that the pointer doesn't cover what it presses.
  Future<void> moveTo(Finder target, double seconds, {Offset beside = Offset.zero}) async {
    final to = stage.tester.getCenter(target) + beside;
    final from = _at;
    final steps = (seconds * fps).round();
    for (var i = 1; i <= steps; i++) {
      final t = i / steps;
      // Slow at both ends, on a slight arc, as a hand moves it.
      final eased = t * t * t * (t * (t * 6 - 15) + 10);
      final way = to - from;
      final arc = Offset(-way.dy, way.dx) * (0.08 * 4 * eased * (1 - eased));
      _at = Offset.lerp(from, to, eased)! + arc;
      await _mouse.moveTo(_at);
      await _frame();
    }
  }

  Future<void> click() async {
    _pressed = true;
    await _mouse.down(_at);
    await hold(0.08);
    await _mouse.up();
    await stage.settle();
    await hold(0.04);
    _pressed = false;
  }

  /// Finishes the recording.
  Future<void> end() async {
    await stage.tester.runAsync(() async {
      await _encoder.stdin.close();
      final code = await _encoder.exitCode;
      if (code != 0) {
        throw StateError('ffmpeg ended with $code: ${await _encoder.stderr.transform(utf8.decoder).join()}');
      }
      File('${stage.out.path}/$name.json').writeAsStringSync(jsonEncode(_frames));
    });
    await _mouse.removePointer();
  }
}

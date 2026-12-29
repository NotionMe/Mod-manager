/// The unpacks running right now and what each still has to write.
///
/// Two readers ask. The unpack's space check: a drop, a background install and an update can unpack at once, and each check reads the free space at its own instant, so two that each fit can pass together and jointly fill the temp folder, a tmpfs on most Linux desktops.
/// The check adds what the others still have to write, as the transfer's check adds what the other transfers still have to fetch (`docs/downloads.md` §4.1).
/// The storage reclaim: a drag-in or file-picker install unpacks with no download job anywhere, so the queue reads idle while an archive is being consumed (`docs/disk-usage.md`).
///
/// An unpacked folder that is waiting (an install question, the drop's next step) is not counted: its bytes are on the volume already, so the free space a check reads has them taken off.
/// The reclaim leaves such a folder alone by its one-hour grace, measured from the newest write inside it.
///
/// A plain static [shared] rather than a provider: `ArchiveService` is a static service with no `ref`, and threading a container into every unpack would record a fact none of its callers care about.
library;

import 'dart:io';

import '../utils/directory_size.dart';
import '../utils/serial_queue.dart';

class UnpacksInFlight {
  /// [written] measures what an unpack's folder holds so far; a walk of the folder by default.
  UnpacksInFlight({Future<int> Function(Directory into)? written}) : _written = written ?? _measure;

  /// The one every unpack registers with.
  static final UnpacksInFlight shared = UnpacksInFlight();

  final Future<int> Function(Directory into) _written;
  final Set<UnpackInFlight> _running = {};
  final SerialQueue _checks = SerialQueue();

  /// Whether an archive is being unpacked, one whose size is not known included.
  bool get isBusy => _running.isNotEmpty;

  /// The unpacks that passed their check and whose size is known.
  int get count => _running.where((unpack) => unpack.writes != null).length;

  /// What the unpacks in flight still have to write, together: each one's listed size less what its folder holds.
  Future<int> stillToWrite() async {
    var total = 0;
    for (final writes in [for (final unpack in _running) ?unpack.writes]) {
      final left = writes.bytes - await _written(writes.into);
      if (left > 0) total += left;
    }
    return total;
  }

  /// Runs [body] alone among the callers of this, so a check and the [UnpackInFlight.writes] it leads to are one step: two checks that ran side by side would each miss the other.
  Future<T> serialised<T>(Future<T> Function() body) => _checks.run(body);

  /// Registers an unpack from its start. Always ended in a `finally`, or the reclaim would be refused for the rest of the session.
  UnpackInFlight begin() {
    final unpack = UnpackInFlight._(this);
    _running.add(unpack);
    return unpack;
  }

  static Future<int> _measure(Directory into) async => (await measureDirectory(into.path)).bytes;
}

/// One running unpack.
class UnpackInFlight {
  UnpackInFlight._(this._all);

  final UnpacksInFlight _all;

  /// What it writes and where, set once its own check has passed; null until then, and for an archive whose size is not known.
  ({int bytes, Directory into})? writes;

  /// Safe to call twice.
  void end() => _all._running.remove(this);
}

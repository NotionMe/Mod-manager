import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../models/addon.dart';
import '../../utils/addon_providers.dart';
import '../../utils/read_listened.dart';
import '../log/logger.dart';
import 'addon_outcome.dart';

final Logger _log = Logger('addons');

/// Runs [body] as the one job of the addon [id], while [addonWorkProvider] says so.
/// Null, with nothing run, when the addon has a job already.
///
/// The job ends once each of [readAfter], the `.future`s of what the addon's card shows, has followed it.
/// Until then the card would offer an Install or an Update that no longer applies.
Future<T?> runAddonWork<T extends Object>(
  ProviderContainer container,
  AddonId id,
  AddonWorkKind kind,
  Future<T> Function(void Function(double? progress) onProgress) body, {
  required List<ProviderListenable<Future<Object?>>> readAfter,
}) async {
  final work = container.read(addonWorkProvider.notifier);
  if (work.state.containsKey(id)) return null;
  void show(double? progress) =>
      work.state = {...work.state, id: (kind: kind, progress: progress)};
  show(null);
  try {
    return await body(show);
  } finally {
    for (final read in readAfter) {
      try {
        await readListened(container, read);
      } catch (e) {
        _log.warning(
          'addon not read again after a job',
          error: e,
          fields: {'addon': id.key},
        );
      }
    }
    work.state = {...work.state}..remove(id);
  }
}

/// What [error], thrown inside the job [kind] of the addon [id], ends it with. A failure is logged.
AddonOutcome addonJobStopped(
  AddonId id,
  AddonWorkKind kind,
  Object error,
  StackTrace stack,
) {
  if (error is! AddonStop) {
    _log.error(
      'addon job failed',
      error: error,
      stack: stack,
      fields: {'addon': id.key, 'job': kind.name},
    );
    return AddonFailed(AddonFailure.write, error);
  }
  if (error.outcome case AddonFailed(:final why, :final error)) {
    _log.warning(
      'addon job failed',
      error: error,
      fields: {'addon': id.key, 'job': kind.name, 'why': why.name},
    );
  }
  return error.outcome;
}

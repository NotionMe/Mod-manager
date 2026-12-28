import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

/// Waits for [future], the `.future` of a provider, and keeps that provider listened to meanwhile.
///
/// Without a listener, a provider that has to start over while it loads only does so at the next read.
/// A plain `container.read` of its future would then never answer.
Future<T> readListened<T>(
  ProviderContainer container,
  ProviderListenable<Future<T>> future,
) async {
  final reading = container.listen(future, (_, _) {});
  try {
    return await reading.read();
  } finally {
    reading.close();
  }
}

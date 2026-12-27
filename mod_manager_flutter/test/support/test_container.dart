import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:mod_manager_flutter/utils/state_providers.dart' show noProviderRetry;

/// A container set up as the app's own is: a load that fails stays failed.
///
/// A provider named twice in [overrides] takes the last one, so a test can replace what its harness overrides.
ProviderContainer testContainer({ProviderContainer? parent, List<Override> overrides = const []}) =>
    ProviderContainer(parent: parent, retry: noProviderRetry, overrides: lastOverrides(overrides));

/// [overrides] with only the last one of each provider or family.
List<Override> lastOverrides(List<Override> overrides) => {
  for (final override in overrides) override.origin: override,
}.values.toList();

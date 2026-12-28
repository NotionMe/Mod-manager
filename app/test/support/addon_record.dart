import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/state_providers.dart';

/// Makes the mod in the folder [modId] an addon in [container]'s record, as a move to the addons does.
Future<void> recordAsAddon(
  ProviderContainer container,
  String modId, {
  AddonId id = AddonId.rabbitFx,
}) async {
  final library = await container.read(libraryProvider.future);
  await container.read(addonsProvider.future);
  final uid = library.singleWhere((mod) => mod.id == modId).uid!;
  final recorded = await container
      .read(addonsProvider.notifier)
      .change(
        (was) => was.withInstalled(id, AddonRecord(uid: uid, folder: modId)),
      );
  expect(recorded, isTrue);
}

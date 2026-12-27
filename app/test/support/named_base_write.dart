import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:zenith/l10n/app_localizations.dart';
import 'package:zenith/models/character_info.dart';
import 'package:zenith/models/gamebanana/gamebanana.dart';
import 'package:zenith/screens/dialogs/named_base_flow.dart';
import 'package:zenith/utils/notifications.dart';

/// [file] fetched as [mod]'s base ([fetchNamedBase]) and written into its folder ([writeFetchedBase]), the two steps
/// run in a row, for the tests of either.
///
/// The fetch's answer ([BaseFetchDeclined], [BaseFetchFailed]) when it handed over no base, otherwise the write's
/// [NamedBaseOutcome].
Future<Object> fetchThenWriteNamedBase(
  BuildContext context,
  WidgetRef ref, {
  required ModInfo mod,
  required int remoteModId,
  required GbFile file,
  required List<String> patchFiles,
}) async {
  final loc = context.loc;
  final notify = context.notify;
  final container = ProviderScope.containerOf(context, listen: false);
  final fetch = await fetchNamedBase(context, ref, mod: mod, remoteModId: remoteModId, file: file, patchFiles: patchFiles);
  if (fetch is! FetchedBase) return fetch;
  return writeFetchedBase(container, loc, notify, fetch);
}

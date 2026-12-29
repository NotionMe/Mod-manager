import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../utils/state_providers.dart';

/// The gate the Library's drop and paste import runs before installing an
/// archive: **false means don't install it.** A Browse download asks the same
/// question as a waiting row in the Downloads panel instead, tested with
/// [installsOfArchiveNow].
///
/// True when the archive's hash is new to the library, when there is no hash to
/// check (null-or-exact — a miss costs nothing and teaches nothing), or when the
/// user chose to install a known duplicate anyway.
///
/// The lookup is shared so the check cannot drift between the marketplace and
/// the Library, and so both get the same freshness guarantee: the library
/// snapshot is invalidated first, because a stale one would name a folder the
/// user has since deleted — and being told you already own something you don't
/// is worse than not being told at all. One extra scan per import, single-digit
/// milliseconds, against an operation that just unpacked an archive.
///
/// Worth knowing what this can and cannot catch. It matches only archives *this
/// build* ingested, since the hash is banked at ingest and cannot be recovered
/// afterwards — a zip is not reproducible from its extracted files. So it finds
/// nothing at all in a library that predates the origin block, and it never
/// matches a re-zipped copy of the same mod: any repack changes the md5 even when
/// the contents are identical. A bonus fast path, never load-bearing.
Future<bool> confirmArchiveNotDuplicate(
  BuildContext context,
  WidgetRef ref,
  String? archiveMd5,
) async {
  if (archiveMd5 == null) return true;

  final installedAs = await installsOfArchiveNow(ref, archiveMd5);
  if (installedAs.isEmpty) return true;

  if (!context.mounted) return false;
  return confirmDuplicateArchive(context, installedAs);
}

/// The library mods an archive of [archiveMd5] was installed as, read from the library as it is now. Empty when
/// none, or when there is no hash to look up.
///
/// The library rather than the index built over it is invalidated: the index is derived, so invalidating only the
/// index would rebuild it from the same cached scan and answer for the library as it was before this install's
/// siblings landed.
Future<List<String>> installsOfArchiveNow(WidgetRef ref, String? archiveMd5) async {
  if (archiveMd5 == null) return const <String>[];
  ref.invalidate(libraryProvider);
  final index = await ref.read(installedModsIndexProvider.future);
  return index.installsOfArchive(archiveMd5);
}

/// Asks whether to install an archive that is byte-identical to one already in
/// the library, for the Library's drop and paste import. Returns true to go
/// ahead. A Browse download says it on its waiting row, in its own words, and
/// the row's Install anyway answers it.
///
/// **The wording is the whole point.** A hash match is a *matching key*, never an
/// integrity or authenticity claim: it says these bytes are the bytes you already
/// unpacked, and nothing about whether either copy is safe or intact. So this says
/// "exactly the same as", and there is no checkmark, no shield, and no "verified".
///
/// Installing anyway is a legitimate choice, which is why this is a question and
/// not a refusal: the same archive genuinely can become a second mod folder, and
/// re-installing is how a user repairs one they broke.
Future<bool> confirmDuplicateArchive(
  BuildContext context,
  List<String> installedAs,
) async {
  final loc = context.loc;
  final answer = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(loc.t('marketplace.duplicate_archive_title')),
      content: Text(
        loc.t(
          'marketplace.duplicate_archive_message',
          params: {'mods': installedAs.join(', ')},
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(loc.t('marketplace.duplicate_archive_skip')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(loc.t('marketplace.duplicate_archive_install')),
        ),
      ],
    ),
  );
  // A dismissed dialog is not consent.
  return answer ?? false;
}

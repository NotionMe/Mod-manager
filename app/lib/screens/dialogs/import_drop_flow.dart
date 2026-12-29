import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/mod_origin_seed.dart';
import '../../services/archive_service.dart';
import '../../services/download/download_queue.dart' show UpdateDeclined;
import '../../services/import_result.dart';
import '../../services/import_review.dart';
import '../../services/import_source.dart';
import '../../services/ingest_origin_builder.dart';
import '../../services/log/confirmations.dart';
import '../../services/log/logger.dart';
import '../../services/mod_manager_service.dart' show ModManagerService;
import '../../services/update_apply/mod_activation_port.dart';
import '../../services/update_apply/update_applier.dart';
import '../../services/patch_scan.dart';
import '../../services/variant_folders.dart';
import '../../utils/addon_providers.dart';
import '../../utils/directory_size.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../components/download_queue_host.dart' show turnOnNewMods;
import '../components/import_failure_message.dart';
import '../components/install_result_feedback.dart';
import 'archive_password_dialog.dart';
import 'duplicate_archive_dialog.dart';
import 'import_progress_dialog.dart';
import 'import_update_flow.dart';
import 'folders_modal.dart';
import 'import_review_dialog.dart';
import 'import_selection_dialog.dart';
import 'patch_install_flow.dart';
import 'patch_install_prompt.dart' show PatchDestination;
import 'restore_snapshot_flow.dart';

final Logger _log = Logger('mods');
final Logger _files = Logger('fileops');

/// What the folders window answered for one mod, and the guess it showed for it.
typedef _AskedInWindow = ({FolderMod mod, ImportGuess? shown});

/// Imports dropped or pasted folders and archives.
///
/// Dropped on a character the user picked, a new mod is filed under that character:
/// the user said so by where they dropped it, so it replaces name detection rather than feeding it. Anywhere else, the character is worked out from the name.
/// For an agent with members, the tile let go over, or the tab on screen, says what it changes ([request]'s place, [guessImport]).
///
/// [context] and [ref] are `ImportHost`'s, so the import and its questions outlive the page it was dropped on.
Future<void> importDropped(BuildContext context, WidgetRef ref, ImportRequest request) async {
  final container = ProviderScope.containerOf(context, listen: false);
  // Captured, so the Working cards below end even if the host is gone by then.
  final notify = context.notify;
  final loc = context.loc;
  NotificationHandle? unpacking;
  NotificationHandle? applying;
  // The bases fetched for new-mod answers, ended in the `finally` if a return comes before their write.
  var bases = PatchBasesFetched.none;

  final files = [for (final path in request.paths) XFile(path)];
  final droppedOn = request.place;

  /// Reads the library again, and says which mods the read could not record an identity for.
  Future<void> loadMods() async {
    await container.read(libraryProvider.notifier).rescan();
    if (!context.mounted || container.read(libraryProvider).hasError) return;
    await reportBackfillWriteFailures(context, ref);
  }

  // Показуємо діалог з прогресом
  bool dialogShown = false;

  try {
    // Збираємо папки і архіви
    final folderPaths = <String>[];
    final archivesToExtract = <XFile>[];
    final successfullyExtractedArchives = <String>[];
    final tempFoldersToCleanup = <String>[];

    // Deletes the temp extract dirs (zzz_archive_extract_*), the whole of each, for an archive whose mods came out a level down as `Mods/<mod>` too.
    // Every archive is unpacked before the first duplicate question, so each return after the unpacking has temp dirs to clean up, a declined duplicate's included.
    Future<void> cleanupTempFolders() => ArchiveService.deleteExtraction(tempFoldersToCleanup);

    // Extracted-folder path -> originating archive base name, used as an extra character-detection hint (the character is often in the archive name).
    final detectionHints = <String, String>{};
    // Extracted-folder path -> the archive it came out of, for the review's source line.
    final archiveOf = <String, XFile>{};
    // Same shape and the same reason: one drop can mix folders from several archives with folders dragged in directly, so provenance is per-folder.
    final originSeeds = <String, ModOriginSeed>{};
    // Extracted-folder path -> the folder its shader files came from, for the picker.
    final shaderSources = <String, String>{};

    // An archive is kept for another try when a folder of it became no mod.
    void keepArchivesOf(Iterable<String> folders) {
      for (final folder in folders) {
        successfullyExtractedArchives.remove(archiveOf[folder]?.path);
      }
    }

    // Set when an archive was recognised as one already in the library and the user chose not to install it again.
    // Distinguishes "you declined" from "there was nothing here" once the folder list comes out empty.
    var declinedDuplicate = false;
    // The same for an archive whose password the user did not give.
    var declinedPassword = false;
    // The same for an item answered Don't install in the folders question.
    var declinedFolders = false;
    // Each dropped item's folders: a dragged folder, or what an archive unpacked to. Each item is asked about on its own, so one item's answer never decides another's.
    final dropped = <({XFile? archive, List<String> folders})>[];
    // The dropped folders that are the library's own, left out: Update it would write a mod from the folder it empties first.
    final fromLibrary = <String>[];

    for (final file in files) {
      // Перевіряємо чи це архів
      if (ArchiveService.isArchiveFile(file.path)) {
        archivesToExtract.add(file);
      } else {
        // Перевіряємо чи це папка
        final dir = Directory(file.path);
        if (await dir.exists()) {
          final library = (await container.read(modManagerServiceProvider.future)).modsPath;
          if (library != null && await isFromLibrary(file.path, library)) {
            fromLibrary.add(path.basename(file.path));
            continue;
          }
          dropped.add((archive: null, folders: [file.path]));
          originSeeds[file.path] = ModOriginSeed.importedFolder;
        }
      }
    }
    if (fromLibrary.isNotEmpty) {
      _log.info('dropped folders of the library left out', fields: {'folders': fromLibrary.length});
      notify.note(loc.t('mods.snackbar.import_from_library'), body: subjectList(loc, fromLibrary));
    }

    // Розархівуємо архіви
    if (archivesToExtract.isNotEmpty) {
      // One line for the batch. The archive service logs each extraction with its own name and result, so a line per file here would say the same thing twice.
      _log.info('extracting dropped archives',
          fields: {'archives': archivesToExtract.length});

      // **Every archive is listed before any is unpacked**, and the locked ones ask for their password one at a time.
      // A dismissed dialog ends that archive's import, since there is no row to come back to. Each listing goes on to its unpack, which then does not list the archive again.
      final passwords = <String, String>{};
      final listings = <String, ArchiveListing>{};
      for (final archiveFile in [...archivesToExtract]) {
        final file = File(archiveFile.path);
        if (!await file.exists()) continue;
        final listing = listings[archiveFile.path] = await ArchiveService.listArchive(file);
        if (!listing.needsPassword) continue;
        if (!context.mounted) return;
        final answer = await showArchivePasswordDialog(context, modName: archiveFile.name, offerModPage: false);
        if (answer is PasswordGiven) {
          passwords[archiveFile.path] = answer.password;
        } else {
          logConfirmation('import.password', accepted: false, subject: archiveFile.name, dismissed: answer == null);
          archivesToExtract.remove(archiveFile);
          declinedPassword = true;
        }
      }

      // **Every archive is unpacked before any is asked about**, so the card for the wait is down before the duplicate question opens rather than over it.
      // None when every archive's password was declined.
      final total = archivesToExtract.length;
      if (total > 0) {
        unpacking = notify.working(
          loc.plural('mods.import_working.unpacking', total, params: {'count': '$total'}),
          body: subjectList(loc, [for (final archive in archivesToExtract) archive.name]),
          progress: total == 1 ? null : 0,
        );
      }
      final extracted = <(XFile, ArchiveExtractionResult)>[];
      for (var i = 0; i < total; i++) {
        final archiveFile = archivesToExtract[i];
        final file = File(archiveFile.path);

        if (!await file.exists()) {
          _log.warning('dropped file is gone',
              fields: {'path': archiveFile.path});
        } else {
          final listing = listings[archiveFile.path];
          var result = await ArchiveService.extractArchive(
            archiveFile: file,
            password: passwords[archiveFile.path],
            listing: listing,
          );
          // A password that did not open it asks again, and the archive is kept for the next try.
          while (result.failure == ExtractFailure.wrongPassword ||
              (result.failure == ExtractFailure.passwordRequired && passwords[archiveFile.path] == null)) {
            if (!context.mounted) break;
            final answer = await showArchivePasswordDialog(
              context,
              modName: archiveFile.name,
              failed: result.failure == ExtractFailure.wrongPassword,
              offerModPage: false,
            );
            if (answer is! PasswordGiven) break;
            passwords[archiveFile.path] = answer.password;
            result = await ArchiveService.extractArchive(archiveFile: file, password: answer.password, listing: listing);
          }
          if (result.failure == ExtractFailure.wrongPassword || result.failure == ExtractFailure.passwordRequired) {
            logConfirmation('import.password', accepted: false, subject: archiveFile.name);
            declinedPassword = true;
          } else if (result.success && result.extractedFolders != null) {
            // Registered for cleanup whatever the duplicate question answers: the folders exist from here.
            tempFoldersToCleanup.addAll(result.extractedFolders!);
            extracted.add((archiveFile, result));
          } else {
            final title = loc.t('mods.snackbar.import_error_title');
            final body = '${archiveFile.name}: ${result.error}';
            final actions = [copyDetailsAction(loc, notify, title: title, body: body)];
            // One archive's card is about that archive, so it becomes the error; several keep going.
            final card = total == 1 ? unpacking : null;
            if (card != null) {
              card.update(kind: NotificationKind.error, title: title, body: body, actions: actions);
              unpacking = null;
            } else {
              notify.error(title, body: body, actions: actions);
            }
          }
        }
        if (total > 1) unpacking?.update(progress: (i + 1) / total);
      }
      unpacking?.dismiss();
      unpacking = null;

      for (final (archiveFile, result) in extracted) {
        // Per archive, not per drop: one drop can mix several archives, and recognising one of them as a duplicate says nothing about the rest.
        // Declining drops this archive's folders and leaves the others alone; its temp dir is cleaned up with the others below.
        if (!context.mounted) {
          await cleanupTempFolders();
          return;
        }
        if (!await confirmArchiveNotDuplicate(
          context,
          ref,
          result.archiveMd5,
        )) {
          declinedDuplicate = true;
          continue;
        }
        dropped.add((archive: archiveFile, folders: result.extractedFolders!));
        shaderSources.addAll(result.shaderSources);
        final archiveBaseName = path.basenameWithoutExtension(
          archiveFile.path,
        );
        for (final folder in result.extractedFolders!) {
          detectionHints[folder] = archiveBaseName;
          archiveOf[folder] = archiveFile;
          originSeeds[folder] = ModOriginSeed.importedArchive(
            archiveMd5: result.archiveMd5,
          );
        }
        // The archive service already logged the result with the folder count and how long it took.
      }
    }

    // **The folders question, per dropped item**, and only for one that holds more than one mod: an archive that unpacked to several folders, or a folder of variants.
    // Shared with the marketplace auto-install via resolveImportSelection. Don't install leaves that item out, and closing the window ends the whole drop.
    //
    // The items where the user picked One mod: the folders to put together, and the name typed for the mod.
    final combined = <({List<String> folders, String name})>[];
    // What the folders window said, by the folder of each mod, a One mod's by its first folder.
    final asked = <String, _AskedInWindow>{};
    // Read before the questions, which guess each mod's character, and before the patch question, which needs the library on disk to offer a destination in it.
    final modManagerService = await ref.read(modManagerServiceProvider.future);
    // The name a folder's mod starts with in the review, where it differs from the folder's own name: a folder of variants installed whole takes the name typed under One mod.
    final defaultNames = <String, String>{};
    // Which dropped item each folder came from, so only mods from the same archive are recorded as siblings.
    final itemOf = <String, String>{};
    for (final item in dropped) {
      var folders = item.folders;
      String? pack;
      if (folders.length == 1) {
        if (await variantFoldersOf(folders.single) case final variants?) {
          pack = folders.single;
          for (final variant in variants) {
            detectionHints[variant] = detectionHints[pack] ?? path.basename(pack);
            if (item.archive case final archive?) archiveOf[variant] = archive;
            originSeeds[variant] = originSeeds[pack]!;
          }
          folders = variants;
        }
      }
      if (!context.mounted) {
        await cleanupTempFolders();
        return;
      }
      final combinedDefault = item.archive == null
          ? path.basename(item.folders.single)
          : path.basenameWithoutExtension(item.archive!.path);
      // What the window showed for each mod, by folder, null for the One mod.
      final shown = <String?, ImportGuess>{};
      final answer = await resolveImportSelection(
        context,
        folders,
        defaultCombinedName: combinedDefault,
        pack: pack,
        shaderSources: shaderSources,
        archiveName: item.archive?.name,
        filingOf: (folder) {
          final guessed = shown[folder] ??= _guessImport(
            modManagerService,
            folder == null ? combinedDefault : path.basename(folder),
            detectionHints[folder ?? folders.first],
            droppedOn,
          );
          return (character: guessed.character, member: guessed.member?.member, memberOpen: guessed.member == null);
        },
      );
      if (answer == null) {
        await cleanupTempFolders();
        return;
      }
      final plan = answer.given;
      if (plan == null) {
        declinedFolders = true;
        continue;
      }
      if (item.archive case final archive?) successfullyExtractedArchives.add(archive.path);
      final key = item.archive?.path ?? item.folders.single;
      if (plan.combine) {
        combined.add((folders: plan.folders, name: plan.combinedName));
        if (plan.oneMod case final mod?) asked[plan.folders.first] = (mod: mod, shown: shown[null]);
      } else {
        folderPaths.addAll(plan.folders);
        defaultNames.addAll(plan.names);
        for (final folder in plan.folders) {
          itemOf[folder] = key;
          // A pack taken whole was shown as the One mod.
          if (plan.modOf(folder) case final mod?) asked[folder] = (mod: mod, shown: shown[folder == pack ? null : folder]);
        }
      }
    }

    if (folderPaths.isEmpty && combined.isEmpty) {
      await cleanupTempFolders();
      // Nothing to say when the user just declined every duplicate, password or folders question — they were asked and answered — or when a note named the library's folders.
      // "No mod folders found" would be a different claim entirely, and a false one.
      if (context.mounted && !declinedDuplicate && !declinedPassword && !declinedFolders && fromLibrary.isEmpty) {
        context.notify.note(
          loc.t('mods.snackbar.import_no_folders_title'),
          body: loc.t('mods.snackbar.import_no_folders_body'),
        );
      }
      return;
    }

    if (!context.mounted) {
      await cleanupTempFolders();
      return;
    }
    final modsPath = modManagerService.modsPath;

    // **The review, before anything is copied** (`docs/importing-mods.md` §2): each mod's name and character as they will be, and what to do about one the library already has. Shown for every drop.
    if (!context.mounted) {
      await cleanupTempFolders();
      return;
    }
    final writing = ref.read(modWritesInProgressProvider);
    final items = await _importItems(
      folders: folderPaths,
      combined: combined,
      names: defaultNames,
      asked: asked,
      archiveOf: archiveOf,
      detectionHints: detectionHints,
      droppedOn: droppedOn,
      service: modManagerService,
    );
    if (!context.mounted) {
      await cleanupTempFolders();
      return;
    }
    final library = ref.read(modsProvider);
    final addons = {for (final mod in ref.read(addonModsProvider).values) mod.id};
    final patches = modsPath == null ? const <String>{} : await _patchesNamedLike(items, library, modsPath);
    if (!context.mounted) {
      await cleanupTempFolders();
      return;
    }
    final review = await showImportReviewDialog(
      context,
      items: items,
      library: [
        for (final mod in library)
          ExistingMod.of(
            mod,
            busy: writing.contains(mod.id),
            isPatch: patches.contains(mod.id),
            isAddon: addons.contains(mod.id),
          ),
      ],
    );
    if (review == null) {
      logConfirmation('import.review', accepted: false, subject: items.map((item) => item.name).join(', '));
      await cleanupTempFolders();
      return;
    }
    logConfirmation(
      'import.review',
      accepted: true,
      subject: items.map((item) => item.name).join(', '),
      fields: {
        'mods': review.rows.length,
        'updates': review.rows.where((row) => row.updates).length,
        'addons_left_out': review.leftOut.length,
      },
    );
    // Nothing is made of these, so their archives stay on the disk.
    for (final row in review.leftOut) {
      keepArchivesOf(row.item.sources);
    }
    final updateRows = [for (final row in review.rows) if (row.updates) row];
    final newRows = [for (final row in review.rows) if (!row.updates) row];
    // What each new mod is called and filed under, by the folder it comes from: the review's answers reach the copy and the patch question through these.
    final reviewedNames = <String, String>{};
    // The names as the review shows them, by final name: a patch is recorded under its own, without the number its folder takes beside a mod of that name.
    final shownNames = {for (final row in newRows) row.finalName: row.item.name.trim()};
    final reviewedCharacters = <String, String>{};
    final reviewedMembers = <String, String?>{};
    final targetNames = <String, String>{};
    // The One mod mods, with the name and character the review gave them.
    final reviewedCombined = <({List<String> folders, String name, String? character, String? member})>[];
    for (final row in newRows) {
      if (row.item.kind == ImportSourceKind.combined) {
        reviewedCombined.add((
          folders: row.item.sources,
          name: row.finalName,
          character: row.character,
          member: row.member?.member,
        ));
        continue;
      }
      final folder = row.item.sources.single;
      reviewedNames[folder] = row.finalName;
      reviewedCharacters[folder] = row.character!;
      reviewedMembers[folder] = row.member?.member;
      if (row.finalName != path.basename(folder)) targetNames[folder] = row.finalName;
    }
    folderPaths
      ..clear()
      ..addAll([
        for (final row in newRows)
          if (row.item.kind != ImportSourceKind.combined) ...row.item.sources,
      ]);
    // Every mod the copy is about to create, in the shape it will create them.
    final creating = [
      ...plannedMods(
        ImportPlan(folders: folderPaths, combine: false, combinedName: ''),
        folderPaths,
        names: reviewedNames,
      ),
      for (final mod in reviewedCombined)
        ...plannedMods(ImportPlan(folders: mod.folders, combine: true, combinedName: mod.name), mod.folders),
    ];

    // **The patch question, before anything is copied.** The same prompt the marketplace install raises, so a patch dragged in gets the same offer:
    // a folder of its own — saying which mod it patches — or straight into the mod it patches.
    //
    // No `patchModId` on this path: a folder off a disk has no mod page, so the write into an existing mod records the patch by the name it was dropped as and the files it placed, with no page.
    // Nothing else about the two flows differs.
    PatchInstallDecision? patchDecision;
    PatchFiling? filing;
    if (modsPath != null && creating.isNotEmpty) {
      if (!context.mounted) {
        await cleanupTempFolders();
        return;
      }
      // **Each named base is fetched and checked before the Importing window**, and one that can't take its patch reopens the patch window with the reason, nothing copied.
      var previous = const <String, PatchDestination>{};
      // The character and member the review gave each mod. It reads a copy of the One mod list, because a patch installed over its base is taken off that list below but still needs its character afterwards.
      final combinedFiling = List.of(reviewedCombined);
      filing = (planned) {
        if (combinedFiling.where((mod) => mod.name == planned).firstOrNull case final mod?) {
          return (character: mod.character, member: mod.member);
        }
        final folder = reviewedNames.entries.where((entry) => entry.value == planned).map((entry) => entry.key).firstOrNull ??
            folderPaths.where((folder) => path.basename(folder) == planned).firstOrNull;
        return (character: reviewedCharacters[folder], member: reviewedMembers[folder]);
      };
      var refusals = const <String, PatchRefused>{};
      while (true) {
        if (!context.mounted) {
          await cleanupTempFolders();
          return;
        }
        patchDecision = await decidePatchInstall(
          context,
          plan: ImportPlan(folders: folderPaths, combine: false, combinedName: ''),
          mods: creating,
          folders: folderPaths,
          modsPath: modsPath,
          names: reviewedNames,
          previous: previous,
          refusals: refusals,
        );
        // Only this prompt can offer "don't install it at all", and only here,
        // where nothing has been written yet.
        if (patchDecision == null || !context.mounted) {
          await cleanupTempFolders();
          return;
        }
        final decided = patchDecision;
        final fetched = await fetchPatchBases(
          context,
          ref,
          decision: decided,
          modsPath: modsPath,
          filing: filing,
        );
        if (fetched case PatchBasesRefused(:final refused)) {
          previous = decided.destinations;
          refusals = refused;
          continue;
        }
        bases = fetched as PatchBasesFetched;
        break;
      }
      // A folder going into an existing mod creates no new mod folder, so it leaves the import entirely and is written afterwards; a patch nobody could be asked about is left out and named.
      leavePatchesOutOfDrop(loc, notify, patchDecision, folderPaths, names: reviewedNames);
      final decided = patchDecision;
      reviewedCombined.removeWhere(
        (mod) => decided.notAsked.contains(mod.name) || decided.overBase.containsKey(mod.name),
      );
    }
    final overBaseCount = bases.fetched.length;

    // Whether a name is an addon's is read again right before the copy, as a busy mod is before its update.
    final leftOutLate = <ImportRow>[];
    for (final row in rowsNowAddons(container, newRows)) {
      final before = folderPaths.length + reviewedCombined.length;
      folderPaths.removeWhere(row.item.sources.contains);
      reviewedCombined.removeWhere((mod) => mod.name == row.finalName);
      // A patch going into a library mod makes nothing of that name, so it goes on.
      if (folderPaths.length + reviewedCombined.length == before) continue;
      leftOutLate.add(row);
      keepArchivesOf(row.item.sources);
      final lines = addonLeftOutLines(loc, row.existing?.id ?? row.finalName);
      notify.error(lines.title, body: lines.body);
    }

    // Every mod the write touches, the updated ones included.
    final expectedCount = folderPaths.length + reviewedCombined.length + updateRows.length + overBaseCount;

    if (context.mounted) {
      dialogShown = true;
      showImportProgressDialog(context, count: expectedCount);
    }

    // One copy for the mods made of one folder each, and one per mod put together with One mod. None when every folder went into a mod that already exists:
    // `importMods` with nothing answers "no mods imported", which the guard below reads as a duplicate — a failure report for an install that is going fine.
    final copies = <({List<String> folders, ImportResult result})>[
      if (folderPaths.isNotEmpty)
        (
          folders: List.of(folderPaths),
          result: await modManagerService.importMods(
            folderPaths,
            detectionHints: detectionHints,
            originSeeds: originSeeds,
            knownCharacters: {for (final folder in folderPaths) folder: reviewedCharacters[folder]!},
            knownMembers: {for (final folder in folderPaths) folder: reviewedMembers[folder]},
            targetNames: targetNames,
            itemOf: itemOf,
          ),
        ),
      for (final mod in reviewedCombined)
        (
          folders: mod.folders,
          result: await modManagerService.importCombinedMod(
            mod.folders,
            mod.name,
            detectionHint: detectionHints[mod.folders.first],
            // Merging folders from different sources yields a mod that is only partly from any one archive,
            // so combineSeeds drops to the least-trusted answer rather than claiming a hash that would imply the whole folder matches a published file.
            origin: IngestOriginBuilder.combineSeeds(mod.folders.map((folder) => originSeeds[folder])),
            knownCharacter: mod.character,
            knownMember: mod.member,
          ),
        ),
    ];
    final importResults = [for (final copy in copies) copy.result];
    // An archive whose copy failed stays on the disk, even when the drop's other mods installed.
    for (final copy in copies) {
      if (copy.result.failure == null) continue;
      keepArchivesOf(copy.folders);
    }

    // **Update it**, inside the same blocking card: each is a snapshot and a rewrite of a folder in the library.
    final updates = await updateFromDropped(
      container: container,
      loc: loc,
      service: modManagerService,
      modsPath: modsPath,
      context: context.mounted ? context : null,
      rows: updateRows,
      originSeeds: originSeeds,
    );

    // **The new folders made base first**, after the new mods and the Update it rows and before the writes into library mods.
    // A dropped folder has no page, so its patch layer is what its seed knows, the archive's md5 for one unpacked from an archive, named after what it was dropped as.
    final decided = patchDecision;
    final overBase = decided == null
        ? const PatchBaseWrites()
        : await writePatchesOverBases(
            loc,
            modManagerService,
            decision: decided,
            bases: bases,
            patchLayer: (planned) {
              final sources = decided.overBase[planned]?.sources.keys ?? const <String>[];
              final layer = IngestOriginBuilder.combineSeeds(sources.map((folder) => originSeeds[folder])).layer();
              return layer.copyWith(name: layer.name ?? shownNames[planned] ?? planned);
            },
            filing: filing,
            container: container,
          );
    bases = PatchBasesFetched.none;

    if (context.mounted && dialogShown) {
      Navigator.of(context).pop();
      dialogShown = false;
    }

    final importedMods = [for (final result in importResults) ...result.imported, ...overBase.made];
    if (context.mounted) {
      // A base the user ended says nothing, and one whose fetch failed said so in its own card.
      showNotificationLines(context, overBase.lines);
    }
    if (context.mounted && updates.failures.isNotEmpty) showNotificationLines(context, updates.failures);

    // A refusal says what it was, beside whatever the updates and the drop's other copies came to. Only a genuine "you already have these" carries no failure.
    for (final result in importResults) {
      if (result.failure case final failure? when context.mounted && result.imported.isEmpty && overBase.made.isEmpty) {
        final lines = importFailureMessage(
          loc,
          failure,
          shortfall: result.shortfall,
          container: container,
        );
        notify.error(lines.title, body: lines.body, actions: lines.actions);
      }
    }

    // Nothing imported *and* nothing to write into an existing mod. With a patch write pending this is an install going fine, not a duplicate.
    if (importedMods.isEmpty && updates.updated.isEmpty && (patchDecision?.writes.isEmpty ?? true)) {
      // Очищаємо тимчасові папки якщо імпорт не вдався
      if (tempFoldersToCleanup.isNotEmpty) {
        _files.debug('cleaning up after a failed import',
            fields: {'folders': tempFoldersToCleanup.length});
        await cleanupTempFolders();
      }
      // One that failed may have changed its mod's folder all the same.
      if (updateRows.isNotEmpty) await loadMods();

      // A row set to Update it was reported by its own card, whatever came of it, and a patch left out by its own;
      // a new mod made base first that did not come is not a mod the library already had.
      if (context.mounted &&
          updateRows.isEmpty &&
          leftOutLate.isEmpty &&
          importResults.every((result) => result.failure == null) &&
          (patchDecision?.notAsked.isEmpty ?? true) &&
          (patchDecision?.newMods.isEmpty ?? true)) {
        context.notify.note(
          loc.t('mods.snackbar.import_duplicates_title'),
          body: loc.t('mods.snackbar.import_duplicates_body'),
        );
      }
      return;
    }

    // Перезавантажуємо список модів
    await loadMods();

    // A rewritten folder looks the same on the grid as it did, so its success is said.
    if (updates.updated.isNotEmpty && context.mounted) {
      final count = updates.updated.length;
      context.notify.done(
        loc.plural('mods.import.updated', count, params: {'count': '$count'}),
        body: subjectList(loc, updates.updated),
      );
    }

    // The folders nothing was made of, whose archives stay for another try.
    final notInstalled = <String>{
      ...updates.failedFolders,
      ...?patchDecision?.notAskedFolders,
      if (patchDecision != null)
        for (final MapEntry(key: planned, value: mod) in patchDecision.overBase.entries)
          if (!overBase.made.contains(planned)) ...mod.sources.keys,
    };

    // **The writes into library mods, now the new folders exist.** They are update-shaped — deactivate, snapshot, place, reactivate.
    // Shared with the marketplace install, so the two cannot do different things with the same answer.
    if (patchDecision != null && modsPath != null) {
      final targets = [for (final write in patchDecision.writes.values) write.into];
      if (targets.isNotEmpty) {
        applying = notify.working(
          targets.length == 1
              ? loc.t('mods.import_working.applying_patch_title')
              : loc.plural('mods.import_working.applying_patch_many', targets.length,
                  params: {'count': '${targets.length}'}),
          body: subjectList(loc, [for (final target in targets) target.modName]),
          characterId: targets.length == 1 ? targets.single.characterId : null,
        );
      }
      final lines = await applyPatchInstall(
        loc,
        notify,
        decision: patchDecision,
        layerNames: shownNames,
        importedMods: importedMods,
        modsPath: modsPath,
        applier: UpdateApplier(
          snapshots: ref.read(snapshotServiceProvider),
          activation: ModManagerActivationPort(modManagerService, leaveOff: (m) => leftOffAfterWrite(container, m)),
        ),
        amend: modManagerService.updateModOrigin,
        onPatched: modManagerService.invalidateKeybinds,
        onPatchedInto: (modId) => forgetUpdateCheck(container, modId),
        onFailed: notInstalled.add,
        restore: (broken) => restoreBrokenAction(container, loc, notify, broken),
        whileWriting: (modId, write) => whilePatchingMod(container, modId, write),
      );
      // One write's own line comes first (`patchInstallLines`), and the card becomes it below the rest.
      final card = applying;
      applying = null;
      if (card != null && targets.length == 1) {
        if (context.mounted) showNotificationLines(context, lines.skip(1));
        final result = lines.first;
        card.update(
          kind: result.kind,
          title: result.title,
          body: result.body,
          characterId: result.characterId,
          actions: result.actions,
          repeat: result.repeat,
        );
      } else {
        card?.dismiss();
        if (context.mounted) showNotificationLines(context, lines);
      }
      // The library was read before these writes, so the patched mods' files and keys are read again.
      if (context.mounted) await ref.read(libraryProvider.notifier).rescan();
    }

    // **Turn on after import**, for the mods this import created and not for the ones it updated, which are put back as they were.
    if (review.turnOn && importedMods.isNotEmpty && context.mounted) {
      final turned = await turnOnNewMods(context, importedMods, ask: true);
      if (turned.failed.isNotEmpty && context.mounted) {
        context.notify.warning(loc.t('marketplace.turn_on_failed_title'), body: turned.failed.join(', '));
      }
    }

    // Reported once, here: nothing re-attempts an origin write, because it happens at ingest and never during a scan.
    // Without this the mod would just be silently untracked for updates with no explanation.
    final originFailures = modManagerService.takeOriginWriteFailures();
    if (originFailures.isNotEmpty && context.mounted) {
      context.notify.warning(
        loc.t('mods.snackbar.origin_write_failed_title'),
        body: loc.t(
          'mods.snackbar.origin_write_failed_body',
          params: {'mods': originFailures.join(', ')},
        ),
      );
    }

    keepArchivesOf(notInstalled);

    // Видаляємо успішно імпортовані архіви
    if (successfullyExtractedArchives.isNotEmpty) {
      _files.debug('deleting consumed archives',
          fields: {'archives': successfullyExtractedArchives.length});
      for (final archivePath in successfullyExtractedArchives) {
        await ArchiveService.deleteArchive(File(archivePath));
      }
    }

    // Очищаємо тимчасові папки після успішного імпорту
    if (tempFoldersToCleanup.isNotEmpty) {
      _files.debug('cleaning up after an import',
          fields: {'folders': tempFoldersToCleanup.length});
      await cleanupTempFolders();
    }

    // Nothing new to report: every folder went into a mod that already exists, and the change is not visible as a card.
    // The "patch applied" notification is the report for that, and a dialog announcing "0 mods imported" over it is worse than no dialog.
    if (context.mounted && importedMods.isNotEmpty) {
      // Показуємо детальне повідомлення про успіх
      final palette = ZenithPalette.of(context);
      // Awaited, so the next import's questions don't open over this window.
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Row(
            children: [
              Icon(Icons.check_circle, color: palette.accent, size: 28),
              const SizedBox(width: 8),
              Expanded(child: Text(loc.t('mods.snackbar.import_success_title'))),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                loc.plural(
                  'mods.import.success',
                  importedMods.length,
                  params: {'count': importedMods.length.toString()},
                ),
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                loc.t('mods.dialog.import_ready'),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: palette.text2),
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: Text(loc.t('mods.dialog.great')),
            ),
          ],
        ),
      );
    }
  } catch (e) {
    // Закриваємо діалог прогресу якщо він відкритий
    if (context.mounted && dialogShown) {
      Navigator.of(context).pop();
    }

    if (context.mounted) {
      final title = loc.t('mods.snackbar.import_error_title');
      notify.error(
        title,
        body: '$e',
        actions: [copyDetailsAction(loc, notify, title: title, body: '$e')],
      );
    }
  } finally {
    unpacking?.dismiss();
    applying?.dismiss();
    for (final base in bases.fetched.values) {
      await base.end(const UpdateDeclined());
    }
  }
}

ImportGuess _guessImport(
  ModManagerService service,
  String name,
  String? hint,
  ImportPlace droppedOn,
) => guessImport(
  service.guessCharacter(name, hint: hint),
  droppedOn: droppedOn.character,
  page: droppedOn.page,
  tab: droppedOn.tab,
);

/// The review's rows: one per mod the import will create, with the name and character the app would give it.
///
/// The character is the one [asked] in the folders window, else the one the user dropped on, else the guess from the names, else none, and the review asks.
/// What a mod of an agent with members changes comes from the window, else the tile or tab it was dropped on, else the names ([guessImport]).
///
/// Each of [folders] becomes a mod of its own, named after the folder unless [names] gives another name. Each entry of [combined] becomes one mod holding its folders.
Future<List<ImportItem>> _importItems({
  required List<String> folders,
  required List<({List<String> folders, String name})> combined,
  required Map<String, String> names,
  required Map<String, _AskedInWindow> asked,
  required Map<String, XFile> archiveOf,
  required Map<String, String> detectionHints,
  required ImportPlace droppedOn,
  required ModManagerService service,
}) async {
  // What the window showed stands, renamed or not; where it showed no character, the typed name is guessed from.
  ImportItem filed(ImportItem item, _AskedInWindow? answer, String? hint) {
    final seen = answer?.shown;
    final guessed = seen?.character != null ? seen! : _guessImport(service, item.name, hint, droppedOn);
    final picked = answer != null && answer.mod.picked ? answer.mod : null;
    return ImportItem(
      id: item.id,
      sources: item.sources,
      label: item.label,
      kind: item.kind,
      name: item.name,
      bytes: item.bytes,
      guessedCharacter: guessed.character,
      guessedMember: guessed.member,
      memberTerm: guessed.memberTerm,
      pickedCharacter: picked?.character,
      pickedMember: picked == null ? null : (member: picked.member),
      isPatch: item.isPatch,
    );
  }

  Future<int?> sizeOf(String folder) async {
    final size = await measureDirectory(folder);
    return size.complete ? size.bytes : null;
  }

  // The folders are measured together, since every row waits for the slowest.
  final allFolders = [...folders, for (final mod in combined) ...mod.folders];
  final measured = await Future.wait([for (final folder in allFolders) sizeOf(folder)]);
  final sizeOfFolder = {for (var i = 0; i < allFolders.length; i++) allFolders[i]: measured[i]};

  // By each row's id, which is unique where two dropped folders can share a name.
  final patches = (await scanPlannedMods([
    for (final folder in folders) PlannedMod(name: folder, sources: {folder: ''}),
    for (final mod in combined)
      PlannedMod(
        name: 'combined:${mod.folders.first}',
        sources: {for (final folder in mod.folders) folder: path.basename(folder)},
      ),
  ])).patchShaped;

  final combinedItems = <ImportItem>[];
  for (final mod in combined) {
    int? total = 0;
    for (final folder in mod.folders) {
      final bytes = sizeOfFolder[folder];
      total = bytes == null || total == null ? null : total + bytes;
    }
    combinedItems.add(
      filed(
        ImportItem(
          id: 'combined:${mod.folders.first}',
          sources: mod.folders,
          label: mod.name,
          kind: ImportSourceKind.combined,
          name: mod.name,
          bytes: total,
          isPatch: patches.contains('combined:${mod.folders.first}'),
        ),
        asked[mod.folders.first],
        detectionHints[mod.folders.first],
      ),
    );
  }

  final foldersPerArchive = <String, int>{};
  for (final folder in folders) {
    final archive = archiveOf[folder];
    if (archive != null) foldersPerArchive.update(archive.path, (n) => n + 1, ifAbsent: () => 1);
  }
  final items = <ImportItem>[];
  for (var i = 0; i < folders.length; i++) {
    final folder = folders[i];
    final folderName = path.basename(folder);
    final name = names[folder] ?? folderName;
    final archive = archiveOf[folder];
    final alone = archive != null && foldersPerArchive[archive.path] == 1;
    items.add(
      filed(
        ImportItem(
          id: folder,
          sources: [folder],
          label: archive == null ? folderName : (alone ? archive.name : '${archive.name}/$folderName'),
          kind: archive == null ? ImportSourceKind.folder : ImportSourceKind.archive,
          name: name,
          bytes: sizeOfFolder[folder],
          isPatch: patches.contains(folder),
        ),
        asked[folder],
        detectionHints[folder],
      ),
    );
  }
  return [...items, ...combinedItems];
}

/// The mods of [library] that are a patch with nothing under it, read from their folders; only those with the name of a patch among [items], since only a patch asks.
Future<Set<String>> _patchesNamedLike(List<ImportItem> items, List<ModInfo> library, String modsPath) async {
  final names = {for (final item in items) if (item.isPatch) item.name.trim().toLowerCase()};
  final scan = await scanPlannedMods([
    for (final mod in library)
      if (names.contains(mod.id.toLowerCase())) PlannedMod(name: mod.id, sources: {path.join(modsPath, mod.id): ''}),
  ]);
  return scan.patchShaped;
}

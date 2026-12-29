import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gamebanana.dart';
import '../../models/install_result.dart';
import '../../models/mod_origin_seed.dart';
import '../../models/origin_enums.dart';
import '../../services/addons/addon_copies.dart';
import '../../services/api_service.dart';
import '../../services/archive_service.dart';
import '../../services/download/download_job.dart';
import '../../services/download/download_queue.dart';
import '../../services/gamebanana/character_skins_tree.dart';
import '../../services/gamebanana/remote_mod_metadata.dart';
import '../../services/import_result.dart';
import '../../services/log/confirmations.dart';
import '../../services/log/logger.dart';
import '../../services/mod_manager_service.dart';
import '../../services/patch_scan.dart';
import '../../services/update_apply/mod_activation_port.dart';
import '../../services/update_apply/update_applier.dart';
import '../../services/update_check.dart' show dismissalAfterTaking;
import '../../services/variant_folders.dart';
import '../../utils/addon_providers.dart';
import '../../utils/gamebanana_url.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/numbered_name.dart';
import '../../utils/read_listened.dart';
import '../../utils/state_providers.dart';
import '../../utils/zzz_characters.dart';
import '../components/extract_failure_message.dart';
import '../components/import_failure_message.dart';
import 'archive_password_dialog.dart';
import 'duplicate_archive_dialog.dart';
import 'folders_modal.dart';
import 'import_selection_dialog.dart';
import 'named_base_flow.dart' show FetchedBase;
import 'patch_install_flow.dart';
import 'patch_install_prompt.dart';
import 'patch_modal.dart' show PatchSource;
import 'restore_snapshot_flow.dart' show restoreBrokenAction;
import 'window_answer.dart';

final _log = Logger('install');

/// What an install keeps between its runs in the install slot: what the unpack produced and the answers so far.
///
/// Held on the waiting job ([DownloadJob.prepared]) so the answer and the finish need not unpack again: extraction is the slow step and scales with the archive (`docs/downloads.md` §10).
class PreparedInstall {
  const PreparedInstall({
    this.folders = const <String>[],
    this.pack,
    this.archiveMd5,
    this.shaderSources = const <String, String>{},
    this.duplicateAnswered = false,
    this.installedAs = const <String>[],
    this.plan,
    this.scan,
    this.destinations,
    this.previousDestinations = const <String, PatchDestination>{},
    this.patchRefusals = const <String, PatchRefused>{},
  });

  /// The unpacked folders in their `zzz_archive_extract_*` directory, or the variants in the only one ([pack]). Empty while the archive waits for its password.
  final List<String> folders;

  /// The archive's only folder when it is a pack of variants, which [folders] then are.
  final String? pack;

  final String? archiveMd5;
  final Map<String, String> shaderSources;

  /// The already-installed question is settled: nothing matched, or the user chose Install anyway.
  final bool duplicateAnswered;

  /// The library mods the identical archive was installed as.
  final List<String> installedAs;

  /// Which folders to install and how; set once one folder came out, or the user picked.
  final ImportPlan? plan;

  /// Both patch rules about [plan]'s mods, taken with that plan.
  final PlannedPatchScan? scan;

  /// Where each patch goes; empty when nothing looked like a patch. Set once settled.
  final Map<String, PatchDestination>? destinations;

  /// The patch answers the finish could not carry out, kept so the window asked again opens on them. Empty unless the patch question is being asked again.
  final Map<String, PatchDestination> previousDestinations;

  /// Why, per planned mod name, for the refused answers among [previousDestinations].
  final Map<String, PatchRefused> patchRefusals;

  bool get unpacked => folders.isNotEmpty;

  /// [askAgain] opens the patch question again: [destinations] goes back to unanswered, and the refused answers are kept with why.
  PreparedInstall copyWith({
    bool? duplicateAnswered,
    List<String>? installedAs,
    ImportPlan? plan,
    PlannedPatchScan? scan,
    Map<String, PatchDestination>? destinations,
    ({Map<String, PatchDestination> previous, Map<String, PatchRefused> refusals})? askAgain,
  }) =>
      PreparedInstall(
        folders: folders,
        pack: pack,
        archiveMd5: archiveMd5,
        shaderSources: shaderSources,
        duplicateAnswered: duplicateAnswered ?? this.duplicateAnswered,
        installedAs: installedAs ?? this.installedAs,
        plan: plan ?? this.plan,
        scan: scan ?? this.scan,
        destinations: askAgain != null ? null : destinations ?? this.destinations,
        // A new answer replaces the refused one, so what was refused about the old one no longer applies.
        previousDestinations: askAgain?.previous ??
            (destinations == null ? previousDestinations : const <String, PatchDestination>{}),
        patchRefusals: askAgain?.refusals ?? (destinations == null ? patchRefusals : const <String, PatchRefused>{}),
      );

  /// This install with its patch question open again: [destinations] could not be carried out for [refusals].
  PreparedInstall askPatchAgain(Map<String, PatchDestination> destinations, Map<String, PatchRefused> refusals) =>
      copyWith(askAgain: (previous: destinations, refusals: refusals));
}

/// What one run of the install in the slot came to.
sealed class InstallStep {
  const InstallStep();
}

/// The install stopped at [wait], keeping [prepared], and frees the slot.
class InstallWaits extends InstallStep {
  const InstallWaits(this.wait, this.prepared);

  final InstallWait wait;
  final PreparedInstall prepared;
}

/// The install ended with [result].
class InstallEnds extends InstallStep {
  const InstallEnds(this.result);

  final InstallResult result;
}

/// Runs a downloaded job's install in the slot. The real one is [runArchiveInstall];
/// a test substitutes its own so the host's sequencing can be exercised without 7z, a mods folder or the network.
typedef ArchiveInstaller = Future<InstallStep> Function(BuildContext context, WidgetRef ref, DownloadJob job);

/// What answering a waiting job's question came to.
sealed class InstallAnswer {
  const InstallAnswer();
}

/// Answered: the job goes back in line with [prepared], or with [password] for the unpack still to run.
class AnswerGiven extends InstallAnswer {
  const AnswerGiven({this.prepared, this.password});

  final PreparedInstall? prepared;
  final String? password;
}

/// A dialog closed without an answer: the job still waits, at [wait], keeping any answers given before it in [prepared].
class AnswerKept extends InstallAnswer {
  const AnswerKept(this.wait, {this.prepared});

  final InstallWait wait;
  final PreparedInstall? prepared;
}

/// Don't install.
class AnswerDeclined extends InstallAnswer {
  const AnswerDeclined();
}

/// Open mod page: the job still waits, and the mod's page opens in Browse.
class AnswerOpenModPage extends InstallAnswer {
  const AnswerOpenModPage();
}

/// Answers a waiting job's question. The real one is [answerInstallQuestion]; a test substitutes its own.
typedef InstallQuestionAsker = Future<InstallAnswer> Function(BuildContext context, WidgetRef ref, DownloadJob job);

/// Turning a downloaded GameBanana archive into a mod folder: the prepare and the finish, the two parts that run in the install slot (`docs/downloads.md` §10).
///
/// **It never opens a window.** It unpacks behind the download's Working card and, where it needs the user, returns [InstallWaits] with the first question that needs asking, in order:
/// the password (before the unpack), already installed, several folders, a patch. Only [answerInstallQuestion], pressed from the panel, asks.
///
/// A job that has waited carries what this kept ([DownloadJob.prepared]), and the run picks up at the first question still open. With none, it finishes.
///
/// **The caller must supply a long-lived context.** Every `loc.t` needs one, and the finish can open the wait window of a patch's named base (`fetchNamedBase`).
/// `DownloadQueueHost` is the caller in production, mounted above the tab switcher for exactly that reason.
///
/// **Only the download is shared with the update path.** This imports the archive as a *new* mod folder while an update's write overwrites an existing one;
/// folding the two together is what would produce a shared "install" that quietly does the wrong one.
Future<InstallStep> runArchiveInstall(BuildContext context, WidgetRef ref, DownloadJob job) async {
  final loc = context.loc;
  final container = ProviderScope.containerOf(context, listen: false);
  final archiveFile = job.archive!;

  var prepared = job.prepared as PreparedInstall? ?? const PreparedInstall();

  if (!prepared.unpacked) {
    final modsPath = (await ApiService.getConfig())['mods_path'] ?? '';
    // Before the unpack, so the archive is kept for the user to retry from.
    if (modsPath.isEmpty) {
      return InstallEnds(InstallResult.error(
        loc.t('marketplace.install_missing_path_title'),
        loc.t('marketplace.install_missing_path_body'),
        actions: [openSettingsAction(loc, container)],
      ));
    }

    // A locked archive given no password is refused by the unpack's own listing, before anything is written.
    final extraction = await ArchiveService.extractArchive(
      archiveFile: archiveFile,
      knownMd5: job.result?.md5,
      // What the download asked to be called, which is not always what it ended up called:
      // a name already taken in the downloads folder becomes `mod (2).rar`, and for an archive with no folder inside it that would become the mod's name.
      nameHint: job.result?.requestedName,
      password: job.password,
    );
    container.read(downloadQueueProvider.notifier).dropPassword(job.seq);

    switch (extraction.failure) {
      case ExtractFailure.wrongPassword:
        return InstallWaits(const InstallWait(InstallQuestion.password, passwordFailed: true), prepared);
      case ExtractFailure.passwordRequired:
        return InstallWaits(const InstallWait(InstallQuestion.password), prepared);
      default:
        break;
    }

    if (!extraction.success) {
      // Keep the archive: the user can still extract it by hand, and telling them where it is turns a dead end into a workaround.
      final lines = extractFailureMessage(
        loc,
        archivePath: archiveFile.path,
        reason: extraction.failure ?? ExtractFailure.other,
        shortfall: extraction.shortfall,
        notify: container.read(notificationsProvider.notifier),
      );
      return InstallEnds(InstallResult.error(lines.title, lines.body, actions: lines.actions));
    }
    // Unpacked, so the archive is spent: the job holds the folders from here.
    await ArchiveService.deleteArchive(archiveFile);

    final folders = extraction.extractedFolders ?? const <String>[];
    if (folders.isEmpty) {
      return InstallEnds(InstallResult.warning(
        loc.t('marketplace.install_empty_title'),
        loc.t('marketplace.install_empty_body'),
      ));
    }
    final variants = folders.length == 1 ? await variantFoldersOf(folders.single) : null;
    prepared = PreparedInstall(
      folders: variants ?? folders,
      pack: variants == null ? null : folders.single,
      archiveMd5: extraction.archiveMd5 ?? job.result?.md5,
      shaderSources: extraction.shaderSources,
    );
  }

  try {
    // Each question's test, without asking it.
    if (!prepared.duplicateAnswered) {
      final installedAs = await installsOfArchiveNow(ref, prepared.archiveMd5);
      if (installedAs.isNotEmpty) {
        return InstallWaits(
          InstallWait(InstallQuestion.alreadyInstalled, installedAs: installedAs),
          prepared.copyWith(installedAs: installedAs),
        );
      }
      prepared = prepared.copyWith(duplicateAnswered: true);
    }

    if (prepared.plan == null) {
      if (prepared.folders.length > 1) {
        return InstallWaits(
          InstallWait(InstallQuestion.severalFolders, folderCount: prepared.folders.length),
          prepared,
        );
      }
      prepared = prepared.copyWith(plan: _singlePlan(prepared.folders));
    }

    if (prepared.destinations == null) {
      final plan = prepared.plan!;
      final scan = prepared.scan ?? await scanPlannedMods(_planned(plan));
      if (scan.patchShaped.isNotEmpty) {
        return InstallWaits(
          InstallWait(InstallQuestion.patch, patchRefused: prepared.patchRefusals.isNotEmpty),
          prepared.copyWith(scan: scan),
        );
      }
      prepared = prepared.copyWith(scan: scan, destinations: const <String, PatchDestination>{});
    }
  } catch (_) {
    await ArchiveService.deleteExtraction(prepared.folders);
    rethrow;
  }

  if (!context.mounted) {
    await ArchiveService.deleteExtraction(prepared.folders);
    return InstallEnds(InstallResult.cancelled());
  }
  container.read(downloadQueueProvider.notifier).installStage(job.seq, InstallStage.installing);
  return _finish(context, ref, job, prepared);
}

/// Answers a waiting job's question from [context], the host's, which outlives the panel.
///
/// Answering runs the questions after it in the same sitting, since the user is now at the screen:
/// Install anyway is followed by the folder picker when several folders came out, and a folder pick by the patch scan of that selection and, when it finds a patch, the prompt.
/// A dialog closed without an answer keeps the job waiting at that question with the answers before it; only Don't install, in the password dialog or the patch prompt, ends it.
///
/// For [InstallQuestion.alreadyInstalled] this is the row's Install anyway, so it needs no dialog of its own.
Future<InstallAnswer> answerInstallQuestion(
  BuildContext context,
  WidgetRef ref,
  DownloadJob job, {
  Future<WindowAnswer<Map<String, PatchDestination>>?> Function(
    BuildContext context, {
    required List<PatchInstallSubject> subjects,
    required List<ModInfo> library,
    bool combined,
  })? prompt,
}) async {
  final addons = knownAddons(ref.read(addonsProvider));
  final wait = job.wait!;
  var prepared = job.prepared as PreparedInstall? ?? const PreparedInstall();

  if (wait.question == InstallQuestion.password) {
    final answer = await showArchivePasswordDialog(
      context,
      modName: job.subject,
      failed: wait.passwordFailed,
      offerModPage: job.mod != null,
    );
    return switch (answer) {
      null => AnswerKept(wait, prepared: prepared),
      PasswordDeclined() => const AnswerDeclined(),
      PasswordOpenModPage() => const AnswerOpenModPage(),
      PasswordGiven(:final password) => AnswerGiven(prepared: prepared, password: password),
    };
  }

  if (wait.question == InstallQuestion.alreadyInstalled) {
    logConfirmation('install.duplicate', accepted: true, subject: job.subject, fields: {'installed_as': wait.installedAs});
    prepared = prepared.copyWith(duplicateAnswered: true);
  }

  if (prepared.plan == null) {
    if (prepared.folders.length > 1) {
      final takenNames = await _libraryNames();
      if (!context.mounted) return AnswerKept(wait, prepared: prepared);
      // From the name the download **asked for**: a collision suffix has no business in the folder picker.
      final archiveName = job.result?.requestedName ?? (job.archive == null ? null : path.basename(job.archive!.path));
      final answer = await resolveImportSelection(
        context,
        prepared.folders,
        defaultCombinedName: path.basenameWithoutExtension(archiveName ?? job.subject),
        pack: prepared.pack,
        shaderSources: prepared.shaderSources,
        archiveName: archiveName,
        characterId: job.characterId,
        filingOf: (_) => (character: job.characterId ?? unknownCharacterId, member: job.characterMember, memberOpen: false),
        takenNames: takenNames,
      );
      if (answer == null) {
        return AnswerKept(
          InstallWait(InstallQuestion.severalFolders, folderCount: prepared.folders.length),
          prepared: prepared,
        );
      }
      final plan = answer.given;
      if (plan == null) {
        logConfirmation('install.folders', accepted: false, subject: job.subject);
        return const AnswerDeclined();
      }
      prepared = prepared.copyWith(plan: plan);
    } else {
      prepared = prepared.copyWith(plan: _singlePlan(prepared.folders));
    }
  }

  if (prepared.destinations == null) {
    final plan = prepared.plan!;
    final scan = prepared.scan ?? await scanPlannedMods(_planned(plan));
    prepared = prepared.copyWith(scan: scan);
    if (scan.patchShaped.isEmpty) {
      prepared = prepared.copyWith(destinations: const <String, PatchDestination>{});
    } else {
      final modsPath = (await ApiService.getConfig())['mods_path'] ?? '';
      final question = await preparePatchQuestion(
        scan: scan,
        addons: addons,
        combined: plan.combine,
        modsPath: modsPath,
        patchModId: job.mod?.idRow,
        patchFileId: job.file.idRow,
        // What the author says this needs. For a patch that is sometimes the mod being patched, and where the library holds it, it leads the destinations with the author's own words on it.
        patchRequirements: job.mod?.requirements ?? const <GbRequirement>[],
        // Asked again after the finish refused an answer: the window opens on the answers with the reason.
        previous: prepared.previousDestinations,
        refusals: prepared.patchRefusals,
      );
      final patchWait = InstallWait(InstallQuestion.patch, patchRefused: prepared.patchRefusals.isNotEmpty);
      if (!context.mounted) return AnswerKept(patchWait, prepared: prepared);
      final answer = prompt != null
          ? await prompt(context, subjects: question.subjects, library: question.library, combined: question.combined)
          : await askPatchInstall(
              context,
              subjects: question.subjects,
              library: question.library,
              combined: question.combined,
              source: PatchSource(
                fileName: job.result?.requestedName ?? job.file.file ?? path.basename(job.archive?.path ?? job.subject),
                bytes: job.file.filesize,
              ),
              characterId: job.characterId,
              patchAuthor: job.mod?.submitter?.name,
            );
      if (answer == null) return AnswerKept(patchWait, prepared: prepared);
      logPatchAnswer(question, answer.given);
      if (answer.declined) return const AnswerDeclined();
      prepared = prepared.copyWith(destinations: answer.given);
    }
  }

  return AnswerGiven(prepared: prepared);
}

ImportPlan _singlePlan(List<String> folders) =>
    ImportPlan(folders: List<String>.from(folders), combine: false, combinedName: '');

/// The mods [plan] makes, under the names the folders window gave them.
List<PlannedMod> _planned(ImportPlan plan) => plannedMods(plan, plan.folders, names: plan.names);

/// The names taken in the mods folder, in lower case.
Future<Set<String>> _libraryNames() async {
  final modsPath = (await ApiService.getConfig())['mods_path'] ?? '';
  if (modsPath.isEmpty) return const <String>{};
  try {
    return {await for (final entry in Directory(modsPath).list()) path.basename(entry.path).toLowerCase()};
  } on FileSystemException catch (error) {
    // The install says what is wrong with the folder; here a taken name is only missed.
    _log.warning('could not list the mods folder for the names taken', error: error);
    return const <String>{};
  }
}

/// The finish, in the slot: the patch writes planned from the kept answers, the folder names,
/// each named base's download and its check, the import, the new folders made base first, the metadata, the patch writes into library mods and the result.
/// Deletes the unpacked folders once it has read them, except when a patch answer can't be carried out: then nothing is installed and the job waits at the patch question again, keeping them.
Future<InstallStep> _finish(BuildContext context, WidgetRef ref, DownloadJob job, PreparedInstall prepared) async {
  final loc = context.loc;
  final container = ProviderScope.containerOf(context, listen: false);
  final mod = job.mod!;
  final file = job.file;
  final plan = prepared.plan!;
  final archiveMd5 = prepared.archiveMd5;
  var keepUnpack = false;
  // Ended in the `finally` when a return comes before their write, so no row stays in progress.
  PatchBasesFetched? fetchedBases;

  try {
    // Read again rather than taken from the prepare: the folder can change between the two.
    final modsPath = (await ApiService.getConfig())['mods_path'] ?? '';
    if (modsPath.isEmpty) {
      return InstallEnds(InstallResult.error(
        loc.t('marketplace.install_missing_path_title'),
        loc.t('marketplace.install_missing_path_body'),
        actions: [openSettingsAction(loc, container)],
      ));
    }

    // The character is often in the archive name rather than the inner folder (or vice versa), so pass the archive base name as an extra detection hint.
    // From the name the download **asked for**.
    final archiveBaseName =
        path.basenameWithoutExtension(job.result?.requestedName ?? job.archive?.path ?? job.subject);

    // **Here rather than at the answer**, because the mod a patch goes into can change between the two; a folder gone by then is the `goneMod` refusal.
    final destinations = prepared.destinations ?? const <String, PatchDestination>{};
    final scan = prepared.scan ?? await scanPlannedMods(_planned(plan));
    final planned = _planned(plan);
    final decision = destinations.isEmpty
        ? PatchInstallDecision(scan: scan)
        : await resolvePatchDestinations(
            scan: scan,
            destinations: destinations,
            folders: plan.folders,
            modsPath: modsPath,
            names: plan.names,
            planned: planned,
          );
    // **A refused answer installs nothing**, the other folders included, and the question waits again with the reason:
    // nothing is imported yet, so the job holds nothing in the library while it waits.
    if (decision.refused.isNotEmpty) {
      keepUnpack = true;
      _log.info('patch answer refused at the finish, asking again', fields: {
        'mods': decision.refused.keys.join(', '),
        'into': [for (final refused in decision.refused.values) refused.mod].join(', '),
        'reasons': [for (final refused in decision.refused.values) refused.reason.name].join(', '),
      });
      return InstallWaits(
        const InstallWait(InstallQuestion.patch, patchRefused: true),
        prepared.askPatchAgain(destinations, decision.refused),
      );
    }

    // **The folders going into an existing mod are not imported at all.**
    // No new mod folder exists at the end of that branch — the library mod the user picked is the one that ends up holding both downloads —
    // so they are taken out of the import and written afterwards, by the update machinery rather than by `importMods`.
    final directoriesToImport = [...plan.folders]..removeWhere((dir) => decision.excludes(dir, names: plan.names));

    // Every folder came out of this one archive, so one seed covers all of them; `archiveMd5` is null-or-exact and a null merely costs the fast path at resolution time.
    final effectiveSeed = _seedFor(mod, file, archiveMd5: archiveMd5);

    // What a mod is filed under: what the user chose for it in the folders window, else what the job carries.
    //
    // It is told to the import rather than left to the autofill below, because that fills absence only, and name detection would already have filled the slot with its guess.
    // The two disagree in exactly the case that matters: a Zhao skin named "Zhao Nicole" reads as Nicole, since the longest matching term wins.
    // Unassigned is told too, for a page that names no character, so the mod is filed there rather than under a guess.
    ({String? character, String? member}) filedAs(FolderMod? asked) {
      final chosen = asked != null && asked.picked;
      final character = chosen ? asked.character : job.characterId;
      // The member goes in beside it, and only for an agent that lists it.
      return (character: character, member: storedMember(character, chosen ? asked.member : job.characterMember));
    }

    // The same, by a planned mod's name.
    ({String? character, String? member}) filing(String planned) =>
        filedAs(plan.oneMod ?? plan.mods.where((asked) => asked.name == planned).firstOrNull);

    // No tree: the job's character and member override the page's.
    final page = RemoteModMetadata.fromMod(mod, tree: CharacterSkinsTree.empty);
    RemoteModMetadata remoteFor(({String? character, String? member}) filed) => RemoteModMetadata(
          description: page.description,
          author: page.author,
          tags: page.tags,
          // Unassigned is stored as absence, so the autofill never writes the placeholder.
          characterId: storedCharacterId(filed.character),
          characterMember: filed.member,
          imageUrls: page.imageUrls,
        );

    // A mod goes in beside whatever has its name: authors use the same folder names, and the variants of one mod often share theirs.
    final reserved = <String>{};
    // Read at the first taken name.
    late final addonFolders = _addonFolders(container);
    Future<String> nameFor(String name) async {
      var free = name;
      if (reserved.contains(name) || !await _isFree(modsPath, name)) {
        // An addon's name is left to the import, which skips it: a second RabbitFX crashes the game.
        if ((await addonFolders).contains(name)) return name;
        free = await _distinctName(modsPath, name, file, reserved);
      }
      reserved.add(free);
      return free;
    }

    final targetNames = <String, String>{};
    if (!plan.combine) {
      for (final dir in directoriesToImport) {
        final name = await nameFor(plan.names[dir] ?? path.basename(dir));
        if (name != path.basename(dir)) targetNames[dir] = name;
      }
    }
    // A new folder made base first is refused when its name is taken, except by an earlier file of the same page.
    final installedFromPage = _installedFromPage(container, job);
    final overBaseNames = <String, String>{
      for (final planned in decision.overBase.keys)
        planned: installedFromPage.contains(planned) ? await nameFor(planned) : planned,
    };

    // **Every base is fetched and checked before anything is imported**, so a base that can't take its patch leaves the library as it was while the question waits again.
    final PatchBasesFetched bases;
    // Only while the app shuts down: under `DownloadQueueHost` the context lives as long as the app.
    if (decision.newMods.isNotEmpty && !context.mounted) return InstallEnds(InstallResult.cancelled());
    switch (await fetchPatchBases(
      context,
      ref,
      decision: decision,
      modsPath: modsPath,
      folderNames: overBaseNames,
      filing: filing,
    )) {
      case PatchBasesRefused(:final refused):
        keepUnpack = true;
        return InstallWaits(
          const InstallWait(InstallQuestion.patch, patchRefused: true),
          prepared.askPatchAgain(destinations, refused),
        );
      case final PatchBasesFetched fetched:
        bases = fetched;
        fetchedBases = fetched;
    }

    final ModManagerService modManager = await ref.read(modManagerServiceProvider.future);
    // The auto-tag map the import returns is deliberately dropped here: the character is the mod page's, or Unassigned when the page names none, so nothing was detected for it to report.
    final importResult = directoriesToImport.isEmpty
        // Everything went into an existing mod. Calling `importMods` with nothing would answer "no mods imported",
        // which the guard below reads as a duplicate — a failure report for an install that is going fine.
        ? const ImportResult.nothing()
        : plan.combine
            ? await modManager.importCombinedMod(
                directoriesToImport,
                await nameFor(plan.combinedName),
                detectionHint: archiveBaseName,
                origin: effectiveSeed,
                knownCharacter: filedAs(plan.oneMod).character,
                knownMember: filedAs(plan.oneMod).member,
              )
            : await modManager.importMods(
                directoriesToImport,
                detectionHints: {
                  for (final dir in directoriesToImport) dir: archiveBaseName,
                },
                originSeeds: {
                  for (final dir in directoriesToImport) dir: effectiveSeed,
                },
                knownCharacters: {
                  for (final dir in directoriesToImport)
                    dir: ?filedAs(plan.modOf(dir)).character,
                },
                knownMembers: {
                  for (final dir in directoriesToImport)
                    dir: ?filedAs(plan.modOf(dir)).member,
                },
                targetNames: targetNames,
              );

    final importedMods = importResult.imported;

    // A refusal is reported as itself: "you already have this mod" is the one thing that is certainly untrue when the volume was full or the copy threw.
    if (importResult.failure case final failure?) {
      final lines = importFailureMessage(
        loc,
        failure,
        shortfall: importResult.shortfall,
        container: container,
      );
      return InstallEnds(InstallResult.error(lines.title, lines.body, actions: lines.actions));
    }

    // This download came off a mod page, so the patch has an identity to record against the folder it went into.
    final patch = PatchIdentity(
      modId: mod.idRow,
      name: mod.name,
      file: file,
      archiveMd5: archiveMd5,
      updatesDismissedUntil: _passedOver(mod, file),
    );
    final overBase = await writePatchesOverBases(
      loc,
      modManager,
      decision: decision,
      bases: bases,
      patchLayer: (_) => patch.layer,
      folderNames: overBaseNames,
      hint: archiveBaseName,
      filing: filing,
      container: container,
    );
    final newMods = [...importedMods, ...overBase.made];

    if (newMods.isEmpty && decision.writes.isEmpty) {
      // The first card is the job's own result, the others beside it.
      if (overBase.lines case [final first, ...final others]) {
        final notify = container.read(notificationsProvider.notifier);
        for (final lines in others) {
          notify.show(lines.kind, lines.title, body: lines.body, actions: lines.actions);
        }
        return InstallEnds(InstallResult.error(first.title, first.body, actions: first.actions));
      }
      // Nothing else to install, and its base did not come: a base that failed ends the job failed with no second card, its own having said why, and the user ending the base ends it as Don't install does.
      if (decision.newMods.isNotEmpty) {
        if (bases.failed.values.firstOrNull case final title?) {
          return InstallEnds(InstallResult.failedAsSaid(title));
        }
        return InstallEnds(InstallResult.cancelled());
      }
      return InstallEnds(InstallResult.note(
        loc.t('marketplace.install_duplicate_title'),
        loc.t('marketplace.install_duplicate_body'),
      ));
    }

    // The mod page we downloaded from knows everything a fresh install otherwise lacks — description, gallery, tags.
    // Fill only what is still blank (an archive can arrive carrying the author's own sidecar, and that text is better than ours).
    // After the import, deliberately: the folders have to exist.
    //
    // Its result is not reported: filling in a description and a gallery is what an install is *for*.
    // What each new mod folder was filed under, by its name.
    final filedFolders = <String, ({String? character, String? member})>{
      for (final dir in directoriesToImport) targetNames[dir] ?? path.basename(dir): filedAs(plan.modOf(dir)),
      for (final planned in decision.overBase.keys) overBaseNames[planned]!: filing(planned),
    };
    ({String? character, String? member}) filedFolder(String name) =>
        plan.combine ? filedAs(plan.oneMod) : filedFolders[name] ?? filedAs(null);
    for (final name in newMods) {
      await modManager.applyRemoteMetadata([name], remoteFor(filedFolder(name)));
    }
    final filed = newMods.isEmpty ? filedAs(null) : filedFolder(newMods.first);
    final filedUnder = storedCharacterId(filed.character);
    // The page is in hand, so the card and the details panel can name its file and author now rather than after a check.
    keepModPages(ref, {mod.idRow: mod});

    // Shared with the drag/drop import: the writes into an existing mod are update-shaped (deactivate → snapshot → place → reactivate, because this overwrites a folder the user is already using).
    final patchedInto = <String>[];
    final patchLines = await applyPatchInstall(
      loc,
      container.read(notificationsProvider.notifier),
      decision: decision,
      importedMods: importedMods,
      modsPath: modsPath,
      applier: UpdateApplier(
        snapshots: ref.read(snapshotServiceProvider),
        activation: ModManagerActivationPort(modManager, leaveOff: (m) => leftOffAfterWrite(container, m)),
      ),
      amend: modManager.updateModOrigin,
      onPatched: modManager.invalidateKeybinds,
      onPatchedInto: (modId) {
        patchedInto.add(modId);
        forgetUpdateCheck(container, modId);
      },
      restore: (broken) => restoreBrokenAction(container, loc, container.read(notificationsProvider.notifier), broken),
      whileWriting: (modId, write) => whilePatchingMod(container, modId, write),
      patch: patch,
    );

    // Drained, so it is reported at most once: nothing re-attempts an origin write, because it happens at ingest and never during a scan.
    // Drained *before* the mounted check below on purpose — if this context is gone the message is lost, which is better than leaving the names queued for the next install to blame on the wrong archive.
    final originFailures = modManager.takeOriginWriteFailures();

    // Every `loc.t` below reads an inherited widget, and the autofill above can run for seconds.
    // Under `DownloadQueueHost` the context lives as long as the app; the check stays because the app can be shutting down.
    // Success, not `cancelled()` — the mod is installed and its metadata is filled; the only thing lost is the sentence describing it.
    if (!context.mounted) {
      return InstallEnds(InstallResult.success(newMods, characterId: filedUnder, filed: filed));
    }

    // **Only what the user has to act on**, each its own warning beside the success.
    final originLines = <NotificationLines>[
      if (originFailures.isNotEmpty)
        NotificationLines(
          loc.t('mods.snackbar.origin_write_failed_title'),
          loc.t('mods.snackbar.origin_write_failed_body', params: {'mods': originFailures.join(', ')}),
        ),
    ];

    if (newMods.isEmpty) {
      final into = [for (final write in decision.writes.values) write.into];
      return InstallEnds(InstallResult.patchesOnly(
        [...patchLines, ...overBase.lines, ...originLines],
        patched: patchedInto,
        characterId: into.where((mod) => patchedInto.contains(mod.modId)).firstOrNull?.characterId,
      ));
    }
    return InstallEnds(InstallResult.success(
      newMods,
      warnings: [...overBase.lines, ...patchLines, ...originLines],
      characterId: filedUnder,
      filed: filed,
    ));
  } finally {
    for (final base in fetchedBases?.fetched.values ?? const <FetchedBase>[]) {
      await base.end(const UpdateDeclined());
    }
    // The import and the patch writes have read them; a job waiting again still needs them.
    if (!keepUnpack) await ArchiveService.deleteExtraction(prepared.folders);
  }
}

/// The origin seed for a file we picked ourselves off a mod page.
///
/// Both confidences are `exact` and that is the honest tier, not an optimistic one: the user chose this row of this mod's file list and we fetched exactly that file id.
/// Nothing here is inferred.
ModOriginSeed _seedFor(GbMod mod, GbFile file, {String? archiveMd5}) {
  return ModOriginSeed(
    provenance: OriginProvenance.downloaded,
    archiveMd5: archiveMd5,
    source: gameBananaSource,
    modId: mod.idRow,
    modIdConfidence: OriginConfidence.exact,
    name: mod.name,
    file: file,
    versionConfidence: OriginConfidence.exact,
    updatesDismissedUntil: _passedOver(mod, file),
  );
}

/// The dismissal a Browse install of [file] records: the newer files [mod]'s page lists were seen beside it and passed over,
/// by the rule an update that takes a file below the newest uses. Null for the newest file.
DateTime? _passedOver(GbMod mod, GbFile file) => dismissalAfterTaking(file, mod.currentFiles ?? const <GbFile>[]);

/// The mod folders other downloads of [job]'s mod page installed this session, by the rows still in the queue.
Set<String> _installedFromPage(ProviderContainer container, DownloadJob job) => {
      for (final other in container.read(downloadQueueProvider))
        if (other.seq != job.seq && other.mod?.idRow == job.mod?.idRow && other.outcome == JobOutcome.installed)
          ...other.installed,
    };

/// The folders of the library's addons, those that are still ordinary mods included ([addonCopiesProvider]).
/// Never fails: when the copies can't be read, only the recorded addons are in it.
Future<Set<String>> _addonFolders(ProviderContainer container) async {
  var copies = const <AddonId, AddonCopy>{};
  try {
    // Until both are read, nothing is a copy.
    await readListened(container, libraryProvider.future);
    await readListened(container, addonsProvider.future);
    copies = await readListened(container, addonCopiesProvider.future);
  } catch (error) {
    _log.warning('addon copies not read for the names taken', error: error);
  }
  return {
    for (final mod in container.read(addonModsProvider).values) mod.id,
    for (final copy in copies.values) copy.mod.id,
  };
}

/// Whether nothing in the library, a link included, has the name [name].
Future<bool> _isFree(String modsPath, String name) async =>
    await FileSystemEntity.type(path.join(modsPath, name), followLinks: false) == FileSystemEntityType.notFound;

/// A free mod folder name for [name] from [file]: its variant label in brackets, `Ellen (white hair ver)`, then a number after that. Never one of [reserved].
Future<String> _distinctName(String modsPath, String name, GbFile file, Set<String> reserved) async {
  final label = _variantLabel(file);
  final base = label == null ? name : '$name ($label)';
  Future<bool> taken(String candidate) async => reserved.contains(candidate) || !await _isFree(modsPath, candidate);
  // Endless with no limit, so never null.
  return (await firstFreeName(base, taken, tryBase: label != null))!;
}

/// The file's variant label (`_sDescription`), else its file name, made fit for a folder name. Null when neither leaves anything.
String? _variantLabel(GbFile file) {
  final description = file.description?.trim() ?? '';
  final raw = description.isNotEmpty ? description : path.basenameWithoutExtension(file.file ?? '');
  var label = raw
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (label.length > 40) label = label.substring(0, 40);
  // Windows refuses a folder name ending in a dot or a space.
  label = label.replaceAll(RegExp(r'[. ]+$'), '');
  return label.isEmpty ? null : label;
}

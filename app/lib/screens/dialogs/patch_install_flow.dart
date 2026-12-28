/// **Installing a patch, for both of the ways a mod gets into the library.**
///
/// A download from the Marketplace and a folder dragged onto the window are the same install once the files exist, and this is the part they share:
/// ask where a patch goes before anything is copied, then perform every write that answer implies once the copy is done.
///
/// **It is two halves because the copy sits between them**, and they have to agree about the same folder:
///
/// - a folder going *into* an existing mod must be taken out of the import, or it lands twice;
/// - an answer that can't be carried out installs nothing and is asked again, so no install falls back to a folder of the patch alone;
/// - nothing may be said or written about a mod the import did not create.
///
/// The one thing the two entry points do not share is the patch's own identity: a Marketplace download knows which mod page and file it is, and a hand-dragged folder has none.
/// Both record the files they wrote; only the first can be checked for updates — see [PatchIdentity].
library;

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gamebanana.dart';
import '../../models/mod_download.dart';
import '../../services/api_service.dart';
import '../../services/folder_contents.dart';
import '../../services/library_file_index.dart';
import '../../services/log/confirmations.dart';
import '../../services/log/logger.dart';
import '../../services/origin_write.dart';
import '../../services/patch_destination_ranking.dart';
import '../../services/patch_detection.dart';
import '../../services/patch_placement.dart';
import '../../services/patch_record.dart';
import '../../services/patch_refusal.dart';
import '../../services/patch_scan.dart';
import '../../services/update_apply/update_applier.dart';
import '../../services/download/download_queue.dart' show UpdateDeclined, UpdateEnd, UpdateFailed, UpdateWritten;
import '../../services/gamebanana/file_selection.dart' show fileDisplayName;
import '../../services/import_result.dart' show ImportFailure;
import '../../services/mod_manager_service.dart' show ModManagerService;
import '../../services/patch_over_base.dart';
import '../../utils/addon_providers.dart';
import '../../utils/notification_actions.dart' show copyDetailsAction;
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../../utils/zzz_characters.dart';
import '../components/import_failure_message.dart';
import 'import_selection_dialog.dart';
import 'named_base_flow.dart';
import 'patch_install_prompt.dart';
import 'update_failure_message.dart';

export '../../services/patch_record.dart' show PatchIdentity;
export '../../services/patch_refusal.dart' show PatchRefusal, PatchRefused;

final _log = Logger('install');

/// The mods [plan] is about to create, in the shape the copy will create them.
///
/// A `separate` install makes one mod per folder, named after it; a `combined` one makes a single mod whose subfolders are named after each source —
/// the same names `importMods` and `importCombinedMod` produce, which is what keeps a pre-import answer and a post-import one about the same folder in agreement.
///
/// [names] maps a source folder to the name the import review gave its mod, where that is not the folder's own.
List<PlannedMod> plannedMods(ImportPlan plan, List<String> folders, {Map<String, String> names = const {}}) =>
    plan.combine
        ? [
            PlannedMod(
              name: plan.combinedName,
              sources: {
                for (final dir in folders) dir: path.basename(dir),
              },
            ),
          ]
        : [
            for (final dir in folders)
              PlannedMod(name: names[dir] ?? path.basename(dir), sources: {dir: ''}),
          ];

/// One patch write the install has worked out and not yet performed.
class PatchWrite {
  const PatchWrite({
    required this.into,
    required this.source,
    required this.incoming,
    required this.existing,
    required this.placement,
  });

  final InstallIntoMod into;
  final Directory source;
  final FolderContents incoming;
  final FolderContents existing;
  final PatchPlacement placement;
}

/// Everything the patch question settled, before anything is copied.
class PatchInstallDecision {
  const PatchInstallDecision({
    required this.scan,
    this.destinations = const <String, PatchDestination>{},
    this.writes = const <String, PatchWrite>{},
    this.refused = const <String, PatchRefused>{},
    this.notAsked = const <String>[],
    this.notAskedFolders = const <String>{},
    this.overBase = const <String, PlannedMod>{},
  });

  /// What both patch rules concluded about the mods this import will create.
  final PlannedPatchScan scan;

  /// What the user answered, per planned mod name. Empty when nothing was asked.
  final Map<String, PatchDestination> destinations;

  /// The writes to perform after the copy, per planned mod name.
  final Map<String, PatchWrite> writes;

  /// The answers that can't be carried out, per planned mod name. Any at all means nothing may be installed: the question is asked again with these on it.
  final Map<String, PatchRefused> refused;

  /// The patch-shaped mods whose question could not be asked, by planned name. Nothing of them is installed.
  final List<String> notAsked;

  /// The source folders of [notAsked].
  final Set<String> notAskedFolders;

  /// The planned mods answered as a new mod over their base, by planned name: made after the import, base first (`fetchPatchBases`, `writePatchesOverBases`), never by it.
  final Map<String, PlannedMod> overBase;

  /// Whether [folder] must be left out of the import: its contents are going into a mod that already exists, or into a new folder made base first, or nobody could be asked where its patch goes.
  ///
  /// [names] is the import review's name for a folder's mod, where it is not the folder's own.
  bool excludes(String folder, {Map<String, String> names = const {}}) =>
      notAskedFolders.contains(folder) ||
      writes.containsKey(names[folder] ?? path.basename(folder)) ||
      overBase.values.any((mod) => mod.sources.containsKey(folder));

  /// The new-mod answers, by planned name: each names the base and the file to fetch.
  Map<String, InstallAsNewMod> get newMods => <String, InstallAsNewMod>{
        for (final entry in destinations.entries)
          if (entry.value case final InstallAsNewMod answer) entry.key: answer,
      };
}

/// Raises the destination prompt. A seam so the phases can be tested without driving a modal.
typedef PatchDestinationPrompt = Future<Map<String, PatchDestination>?>
    Function(
  BuildContext context, {
  required List<PatchInstallSubject> subjects,
  required List<ModInfo> library,
  bool combined,
});

/// **Phase one: both patch rules, and the question they raise, before the copy.**
///
/// The answer exists as soon as the folders do, and asking here is the whole difference between offering a destination and warning about a folder the user then has to go and find again.
///
/// Returns **null when the user declined the install** — a patch with nothing to patch is a folder they may well not want, and this is the last point at which nothing has been written.
///
/// **It asks until the answer can be carried out.** An answer refused by [resolvePatchDestinations] reopens the window on the answers given,
/// with the reason on the refused one, so the decision it returns refuses nothing.
/// [previous] and [refusals] open it that way from the start, for a base the drop fetched and refused ([fetchPatchBases]).
///
/// [patchModId] is the download's own mod page, when it has one; a hand-dragged folder simply has none.
/// The page may be named as what the patch applies to, as a fix file on its base's own page is: only the patch's own file is refused, which [preparePatchQuestion] takes as `patchFileId`.
///
/// [patchRequirements] is what that page's author declared it needs. A requirement linking a mod page is sometimes the mod being patched,
/// and where the library holds that mod it goes to the top of the destinations with the author's own words on it. It is never an answer — see [GbRequirement].
///
/// [mods] is the mods about to be created, for a drop where some are put together with One mod and some are not; null works them out from [plan].
/// [folders] is then only the folders that become a mod each, since only those can be added to a mod already in the library.
Future<PatchInstallDecision?> decidePatchInstall(
  BuildContext context, {
  required ImportPlan plan,
  required List<String> folders,
  required String modsPath,
  int? patchModId,
  List<GbRequirement> patchRequirements = const <GbRequirement>[],
  PatchDestinationPrompt prompt = showPatchInstallPrompt,
  Map<String, String> names = const {},
  Map<String, PatchDestination> previous = const <String, PatchDestination>{},
  Map<String, PatchRefused> refusals = const <String, PatchRefused>{},
  List<PlannedMod>? mods,
}) async {
  // Read before the scan, since the page can be gone after it. With the page gone already nothing is asked.
  final addons = context.mounted
      ? knownAddons(ProviderScope.containerOf(context, listen: false).read(addonsProvider))
      : const AddonsData();
  // Scoped by the import picker, which is what decides where one resulting mod ends and the next begins:
  // judged folder by folder, an ordinary mod that ships its textures in one folder and its `.ini` in another reads as a patch.
  final planned = mods ?? plannedMods(plan, folders, names: names);
  final scan = await scanPlannedMods(planned);
  if (scan.patchShaped.isEmpty) return PatchInstallDecision(scan: scan);
  // Only a patch put together with One mod loses "Add it to a mod you already have"; the other patches keep it.
  final combinedMods = {
    for (final mod in planned)
      if (mod.sources.values.any((subfolder) => subfolder.isNotEmpty)) mod.name,
  };

  while (true) {
    final question = await preparePatchQuestion(
      scan: scan,
      addons: addons,
      combined: false,
      combinedMods: combinedMods,
      modsPath: modsPath,
      patchModId: patchModId,
      patchRequirements: patchRequirements,
      previous: previous,
      refusals: refusals,
    );

    // **Unable to ask is neither declined nor answered.** The scan is disk I/O and the caller's context can be gone by the time it finishes.
    // Cancelling would throw away the whole drop because a tab was switched, and installing the patches as mods of their own makes folders that do nothing in the game;
    // so the rest installs and the patches are left out, which the caller says.
    if (!context.mounted) {
      final patches = scan.patchShaped.toSet();
      return PatchInstallDecision(
        scan: scan,
        notAsked: [for (final mod in planned) if (patches.contains(mod.name)) mod.name],
        notAskedFolders: {
          for (final mod in planned)
            if (patches.contains(mod.name)) ...mod.sources.keys,
        },
      );
    }

    final answered = await prompt(
      context,
      subjects: question.subjects,
      library: question.library,
      combined: question.combined,
    );
    logPatchAnswer(question, answered);
    if (answered == null) return null;

    final decision = await resolvePatchDestinations(
      scan: scan,
      destinations: answered,
      folders: folders,
      modsPath: modsPath,
      names: names,
      planned: planned,
    );
    if (decision.refused.isEmpty) return decision;
    previous = answered;
    refusals = decision.refused;
  }
}

/// What the patch prompt shows, read at the moment it opens.
class PatchQuestion {
  const PatchQuestion({
    required this.scan,
    required this.subjects,
    required this.library,
    required this.combined,
    required this.ranked,
  });

  final PlannedPatchScan scan;
  final List<PatchInstallSubject> subjects;
  final List<ModInfo> library;
  final bool combined;

  /// How the ranking placed each library folder, per planned mod name, for the log of the answer.
  final Map<String, List<DestinationRank>> ranked;
}

/// Reads what the patch prompt for [scan]'s patch-shaped mods offers: the library and each patch's likeliest destinations.
/// Shared by the drop's import and a waiting download's answer, so the two offer the same.
///
/// [addons] are left out of the library, since only the Addons page writes into their folders.
/// [library] is for a question asked outside an install, where the library the app holds is current.
/// [previous] and [refusals] are for a question asked again after an answer could not be carried out, per planned mod name: the window opens on them.
/// [combined] takes "Add it to a mod you already have" away from every patch, [combinedMods] only from the patches it names.
Future<PatchQuestion> preparePatchQuestion({
  required PlannedPatchScan scan,
  required AddonsData addons,
  required bool combined,
  Set<String> combinedMods = const {},
  required String modsPath,
  int? patchModId,
  int? patchFileId,
  List<GbRequirement> patchRequirements = const <GbRequirement>[],
  List<ModInfo>? library,
  Map<String, PatchDestination> previous = const <String, PatchDestination>{},
  Map<String, PatchRefused> refusals = const <String, PatchRefused>{},
}) async {
  // **Read here rather than handed in** for an install, and after the scan has established there is something to ask about,
  // so an ordinary install pays nothing for it. See [_libraryNow]: what this prompt lists has to be the library as it is when the prompt opens.
  library = ordinaryModsIn(library ?? await _libraryNow(), addons);

  // Only where a library destination is on offer at all: a combined install does not get that choice, so the walk would have no reader.
  final ranked = combined || scan.patchShaped.every(combinedMods.contains)
      ? const <String, List<DestinationRank>>{}
      : await rankPatchDestinations(
          scan: scan,
          library: library,
          modsPath: modsPath,
          patchRequirements: patchRequirements,
        );

  // The mods the page links, which the new-mod card lists first. Linked is not named: none is picked.
  final suggested = {
    for (final requirement in patchRequirements)
      ?requirement.modId,
  }.toList();

  return PatchQuestion(
    scan: scan,
    subjects: [
      for (final name in scan.patchShaped)
        PatchInstallSubject(
          modName: name,
          patchModId: patchModId,
          patchFileId: patchFileId,
          kind: scan.assetPatches.containsKey(name) ? PatchKind.assets : PatchKind.references,
          destinations: combinedMods.contains(name) ? const <DestinationRank>[] : ranked[name] ?? const <DestinationRank>[],
          missingFiles: patchFilesNamed(scan.contents[name] ?? FolderContents.empty, assets: scan.assetPatches.containsKey(name)),
          previous: previous[name],
          refused: refusals[name],
          suggestedBases: suggested,
          // On the scan's own walk, the check the finish makes again (`patchRefusalFor`).
          check: combined || combinedMods.contains(name)
              ? null
              : (mod) => checkPickedMod(scan.contents[name] ?? FolderContents.empty, mod, modsPath: modsPath),
          combined: combinedMods.contains(name),
        ),
    ],
    library: library,
    combined: combined,
    ranked: ranked,
  );
}

/// Why the library mod [mod] can't take a patch of [incoming], read from its folder now; null when it can.
Future<PatchRefused?> checkPickedMod(FolderContents incoming, ModInfo mod, {required String modsPath}) async {
  final folder = Directory(path.join(modsPath, mod.id));
  final existing = await folder.exists() ? await readFolderContents(folder) : null;
  return switch (patchRefusalFor(incoming: incoming, existing: existing)) {
    final reason? => PatchRefused(reason, mod.name),
    null => null,
  };
}

/// What the patch window lists under its disclosure, lower-cased basenames sorted:
/// for a patch by its `.ini`, what that `.ini` asks for and [contents] does not carry; for a patch of game files alone ([assets]), those files.
List<String> patchFilesNamed(FolderContents contents, {required bool assets}) => patchWindowNames(assets
    ? contents.files.where(isGameAsset)
    : assessPatchShape(
        references: contents.references,
        files: contents.files,
        directories: contents.directories,
        hasIni: contents.hasIni,
      ).missing);

/// [paths] as the patch window lists them: lower-cased basenames, each once, sorted.
List<String> patchWindowNames(Iterable<String> paths) =>
    {for (final file in paths) path.basename(file).toLowerCase()}.toList()..sort();

/// Logs the patch prompt's answer where it is consumed: a decline as loudly as an accept, and per subject where it went and how the ranking had placed that folder —
/// the only evidence that will ever accumulate about whether the ordering in `docs/patch-destinations.md` is worth having.
void logPatchAnswer(PatchQuestion question, Map<String, PatchDestination>? answered) {
  if (answered == null) {
    logConfirmation('patch.install', accepted: false, subject: question.scan.patchShaped.join(', '));
    return;
  }
  for (final entry in answered.entries) {
    final into = entry.value;
    final order = question.ranked[entry.key] ?? const <DestinationRank>[];
    logConfirmation('patch.destination',
        accepted: true,
        subject: entry.key,
        fields: {
          'destination': into is InstallIntoMod ? into.modName : 'new folder',
          if (into is InstallIntoMod) 'rank_of_choice': order.indexWhere((r) => r.modId == into.modId) + 1,
          if (into is InstallAsNewMod) ...{'base_mod': into.base.modId, 'base_file': into.baseFile.idRow},
        });
  }
}

/// The drop's import after its patch answer, before the copy:
/// takes the folders [decision] leaves out of [folders] (one going into a mod that exists, or a patch nobody could be asked about) and raises the card naming the patches left out that way.
///
/// [notify] is the center captured before the scan, since the page is gone when the window could not be asked.
/// [names] is the import review's name for a folder's mod, where it is not the folder's own.
void leavePatchesOutOfDrop(
  AppLocalizations loc,
  NotificationCenter notify,
  PatchInstallDecision decision,
  List<String> folders, {
  Map<String, String> names = const {},
}) {
  if (patchNotAskedLine(loc, decision) case final line?) notify.warning(line.title, body: line.body);
  folders.removeWhere((folder) => decision.excludes(folder, names: names));
}

/// What a drop says about the patches it left out because its window could not be asked; null when there were none.
NotificationLines? patchNotAskedLine(AppLocalizations loc, PatchInstallDecision decision) => decision.notAsked.isEmpty
    ? null
    : NotificationLines(
        loc.plural('mods.snackbar.patch_not_asked_title', decision.notAsked.length,
            params: {'count': '${decision.notAsked.length}'}),
        loc.plural('mods.snackbar.patch_not_asked_body', decision.notAsked.length,
            params: {'mods': decision.notAsked.join(', ')}),
      );

/// The library as it is **on disk, at the moment the prompt opens**.
///
/// Read past `libraryProvider` rather than out of it, and that is not a doubt about the provider:
/// this question is asked **in the middle of the install that changes the answer**, before anything invalidates the library.
/// The folder the patch belongs in can be one the same archive unpacked seconds ago, and a patch installed straight after the mod it patches was offered every folder in the library **except that one**.
///
/// One read of the library's folders, without the in-game keys a full scan adds,
/// and only for an install that has something to ask.
///
/// Empty when the library cannot be read, and the prompt says so out loud rather than falling back to an older list —
/// being offered a folder that is no longer there is worse than not being offered one.
Future<List<ModInfo>> _libraryNow() async {
  try {
    return await ApiService.getMods();
  } catch (e) {
    _log.warning('could not read the library for the patch prompt',
        error: e);
    return const <ModInfo>[];
  }
}

/// Puts each patch's likeliest destinations first, per patch-shaped mod.
///
/// Composition only: the walk is `library_file_index.dart`, the order is `patch_destination_ranking.dart`,
/// and the one judgement made here is that a **library folder** answers for an author's requirement when that folder's recorded origin is the mod the author linked.
/// An untracked folder can never match one, which is correct — nothing says what it is.
///
/// Runs before the prompt opens rather than inside it, so the dialog stays a widget that renders what it is given.
Future<Map<String, List<DestinationRank>>> rankPatchDestinations({
  required PlannedPatchScan scan,
  required List<ModInfo> library,
  required String modsPath,
  List<GbRequirement> patchRequirements = const <GbRequirement>[],
}) async {
  if (library.isEmpty || scan.patchShaped.isEmpty) {
    return const <String, List<DestinationRank>>{};
  }

  final names = await readLibraryFileNames(
    modIds: [for (final mod in library) mod.id],
    modsPath: modsPath,
  );

  final declared = <int>{
    for (final requirement in patchRequirements)
      if (requirement.modId != null) requirement.modId!,
  };
  final required = <String>{
    for (final mod in library)
      // **Any layer the folder holds**, not only what it is: a mod the patch's page names is "already installed" whether it sits at the bottom of some folder or was written into one.
      if (mod.origin?.trackable
              .any((download) => declared.contains(download.modId)) ??
          false)
        mod.id,
  };

  return <String, List<DestinationRank>>{
    for (final name in scan.patchShaped)
      name: rankDestinations(
        fingerprint: destinationFingerprint(
          scan.contents[name] ?? FolderContents.empty,
        ),
        libraryFiles: names,
        requiredMods: required,
      ),
  };
}

/// What the answers mean for the copy that is about to run.
///
/// Every write is resolved **before** anything is copied, so an answer that can't be carried out installs nothing:
/// any [PatchInstallDecision.refused] sends the question back to the user with its reason.
Future<PatchInstallDecision> resolvePatchDestinations({
  required PlannedPatchScan scan,
  required Map<String, PatchDestination> destinations,
  required List<String> folders,
  required String modsPath,
  Map<String, String> names = const {},
  List<PlannedMod>? planned,
}) async {
  final sourceOfPlanned = <String, String>{
    for (final dir in folders) names[dir] ?? path.basename(dir): dir,
  };
  final plannedByName = {
    for (final mod in planned ?? plannedMods(_singlePlan(folders), folders, names: names)) mod.name: mod,
  };

  final writes = <String, PatchWrite>{};
  final refused = <String, PatchRefused>{};
  final overBase = <String, PlannedMod>{};
  for (final entry in destinations.entries) {
    if (entry.value is InstallAsNewMod) {
      if (plannedByName[entry.key] case final mod?) overBase[entry.key] = mod;
      continue;
    }
    if (entry.value is! InstallIntoMod) continue;
    final into = entry.value as InstallIntoMod;
    final source = sourceOfPlanned[entry.key];
    if (source == null) continue;

    final outcome = await _planPatchWrite(
      source: Directory(source),
      modsPath: modsPath,
      into: into,
    );
    if (outcome.write case final write?) {
      writes[entry.key] = write;
    } else {
      refused[entry.key] = PatchRefused(outcome.refusal!, into.modName);
    }
  }

  return PatchInstallDecision(
    scan: scan,
    destinations: destinations,
    writes: writes,
    refused: refused,
    overBase: overBase,
  );
}

ImportPlan _singlePlan(List<String> folders) => ImportPlan(folders: folders, combine: false, combinedName: '');

/// Works out where a patch's files would land, or **why they cannot**.
Future<({PatchWrite? write, PatchRefusal? refusal})> _planPatchWrite({
  required Directory source,
  required String modsPath,
  required InstallIntoMod into,
}) async {
  final target = Directory(path.join(modsPath, into.modId));
  final incoming = await readFolderContents(source);
  final existing = await target.exists() ? await readFolderContents(target) : null;
  final check = checkPatchPlacement(incoming: incoming, existing: existing);
  final placement = check.placement;
  if (placement == null) return (write: null, refusal: check.refusal);

  return (
    write: PatchWrite(
      into: into,
      source: source,
      incoming: incoming,
      existing: existing!,
      placement: placement,
    ),
    refusal: null,
  );
}

/// **Phase two: the writes into library mods, once the copy has run.**
///
/// A patch going into an existing mod is written **update-shaped** — deactivate, snapshot, place, reactivate —
/// because it overwrites a folder the user is already using and the snapshot is the only way back.
/// A patch answered as a new mod is not here: its folder is made base first ([writePatchesOverBases]).
///
/// Returns what to tell the user, in the order it should be told.
/// [onPatched] is told each existing mod a patch was written into, or failed to be, so its cached in-game keys are read again.
/// [onPatchedInto] is told only the ones it was written into and recorded in, so their session verdicts are dropped (`forgetUpdateCheck`):
/// a verdict names the folder's layers, and the patch changed them.
Future<List<NotificationLines>> applyPatchInstall(
  AppLocalizations loc,
  NotificationCenter notify, {
  required PatchInstallDecision decision,
  required Iterable<String> importedMods,
  required String modsPath,
  required UpdateApplier applier,
  required OriginWriter amend,
  PatchIdentity? patch,

  /// What a dragged patch is called in the mod's record, by planned name, where that is not the planned name.
  Map<String, String> layerNames = const {},
  void Function(String modId)? onPatched,
  void Function(String modId)? onPatchedInto,

  /// Told the source folder of each patch that did not go in or was not recorded.
  void Function(String folder)? onFailed,

  /// Restore for a mod its write left broken (`restoreBrokenAction`).
  NotificationAction? Function(BrokenMod? broken)? restore,

  /// Runs each write into an existing mod, so the app knows that mod's folder is being written ([whilePatchingMod]). Without it the write just runs.
  Future<UpdateApplyResult> Function(String modId, Future<UpdateApplyResult> Function() write)? whileWriting,
}) async {
  final patchedInto = <String, InstallIntoMod>{};
  final failures = <NotificationLines>[];
  final guard = whileWriting ?? (_, write) => write();

  for (final entry in decision.writes.entries) {
    final write = entry.value;
    OriginWriteResult? recorded;
    // The record is written inside the same guard as the files, so the folder reads as being written until both are.
    final result = await guard(write.into.modId, () async {
      final applied = await applier.applyPatchInto(
        modName: write.into.modId,
        modFolder: Directory(path.join(modsPath, write.into.modId)),
        source: write.source,
        incoming: write.incoming,
        existing: write.existing,
        placement: write.placement,
      );
      if (!applied.success) return applied;
      // Recorded on top of the target with the files it actually wrote, in the target's paths, under the uid its kept copies are filed by.
      // A dragged folder has no mod page, so its layer has no id and is named after what it was dropped as; its file list is what lets a base update put it back.
      recorded = await amend(
        write.into.modId,
        (current) => withAppliedPatch(
          current,
          (patch?.layer ?? ModDownload(name: layerNames[entry.key] ?? entry.key)).copyWith(uid: applied.layerUid, files: applied.writtenFiles),
        ),
      );
      return applied;
    });
    // A failed copy may have changed the folder part-way, so the keys are read again either way.
    onPatched?.call(write.into.modId);
    if (!result.success) {
      onFailed?.call(write.source.path);
      failures.add(_patchWriteFailed(loc, notify, result, write.into, restore?.call(result.brokenMod(write.into.modId))));
      continue;
    }
    if (recorded?.ok != true) {
      onFailed?.call(write.source.path);
      failures.add(notRecordedMessage(loc, write.into.modName, notify, characterId: write.into.characterId));
      continue;
    }
    onPatchedInto?.call(write.into.modId);
    patchedInto[entry.key] = write.into;
  }

  return patchInstallLines(
    loc,
    decision: decision,
    importedMods: importedMods,
    patchedInto: patchedInto,
    failures: failures,
  );
}

/// [applyPatchInstall]'s `whileWriting` for a real library: runs [write] with the mod [modId] marked as being written.
/// A mod that has become an addon since the user picked it is left alone.
Future<UpdateApplyResult> whilePatchingMod(
  ProviderContainer container,
  String modId,
  Future<UpdateApplyResult> Function() write,
) async {
  if (addonOfMod(container, modId) != null) return UpdateApplyResult.failed(UpdateApplyFailure.nowAddon);
  return whileWritingMod(container, modId, write, kind: ModWriteKind.patchInstall);
}

/// What a patch that did not go into [into] says.
NotificationLines _patchWriteFailed(
  AppLocalizations loc,
  NotificationCenter notify,
  UpdateApplyResult result,
  InstallIntoMod into,
  NotificationAction? restore,
) {
  final lines = updateFailureMessage(loc, result, into.modName, notify, restore: restore);
  return NotificationLines(lines.title, lines.body, kind: lines.kind, characterId: into.characterId, actions: lines.actions);
}

/// What an install says about the patches it found, in the order it says it.
///
/// **Only what the user has to act on**, and each as its own card rather than more text under the success: a mod that arrived broken must not read like a mod that arrived.
///
/// The writes' own results come first, so with one write the first line is its result: the drag/drop import turns its Working card into that line.
List<NotificationLines> patchInstallLines(
  AppLocalizations loc, {
  required PatchInstallDecision decision,
  required Iterable<String> importedMods,
  required Map<String, InstallIntoMod> patchedInto,
  required List<NotificationLines> failures,
}) {
  final imported = importedMods.toSet();
  final scan = decision.scan;

  return <NotificationLines>[
    // **A change the user cannot see reports its success.** The patch went into somebody else's folder, so there is no new card to look at —
    // and the one thing they need to know is that a copy was saved first. Several in a row count on one card, which lists the mods.
    for (final into in patchedInto.values)
      NotificationLines(
        loc.t('mods.snackbar.patch_applied_title'),
        loc.t('mods.snackbar.patch_applied_body',
            params: {'mod': into.modName}),
        kind: NotificationKind.done,
        characterId: into.characterId,
        repeat: NotificationRepeat(
          'patch-applied',
          subjects: [into.modName],
          body: (count) => loc.plural('mods.snackbar.patch_applied_many', count, params: {'count': '$count'}),
        ),
      ),
    ...failures,
    // Not staying: this one describes a folder that is not a mod at all — a `previews` folder installed on its own — where there is nothing to finish.
    if (scan.incomplete.where(imported.contains) case final mods
        when mods.isNotEmpty)
      NotificationLines(
        loc.t('mods.snackbar.import_no_ini_title'),
        loc.t('mods.snackbar.import_no_ini_body',
            params: {'mods': mods.join(', ')}),
      ),
  ];
}

/// The character and member a planned mod is filed under, as the import is told them; null fields leave them to the name.
typedef PatchFiling = ({String? character, String? member}) Function(String planned);

/// [fetchNamedBase]'s shape.
typedef NamedBaseFetcher = Future<BaseFetch> Function(
  BuildContext context,
  WidgetRef ref, {
  required ModInfo mod,
  required int remoteModId,
  required GbFile file,
  required List<String> patchFiles,
});

/// The bases the new-mod answers name, fetched and checked before anything of an install is written.
sealed class PatchBases {
  const PatchBases();
}

/// Every base was fetched, declined or failed, or not fetched for a taken name, and none was refused.
final class PatchBasesFetched extends PatchBases {
  const PatchBasesFetched({
    this.fetched = const <String, FetchedBase>{},
    this.declined = const <String>{},
    this.failed = const <String, String>{},
    this.taken = const <String>{},
  });

  static const PatchBasesFetched none = PatchBasesFetched();

  /// The bases ready to be written, by planned name; each row stays in progress until [writePatchesOverBases] ends it.
  final Map<String, FetchedBase> fetched;

  /// The planned mods whose base the user ended: nothing of them installs.
  final Set<String> declined;

  /// The planned mods whose base fetch failed, each with the title of the card that said so: nothing of them installs.
  final Map<String, String> failed;

  /// The planned mods whose folder name another folder of the library has: their base is not downloaded, and nothing of them installs.
  final Set<String> taken;
}

/// A base the user picked can't take its patch: every base fetched is ended, and the question is asked again with these on it.
final class PatchBasesRefused extends PatchBases {
  const PatchBasesRefused(this.refused);

  final Map<String, PatchRefused> refused;
}

/// Fetches the base of each new-mod answer in [decision], one at a time, each in its own wait window ([fetchNamedBase]), and checks the patch can go over it.
/// A base that gives no folder to write as the mod is `unusableBase`, and one whose file holds the patch's files twice is `brokenBase`:
/// either ends every base fetched so far and returns [PatchBasesRefused].
///
/// [folderNames] is each planned mod's folder name where the install changed it; a name another folder in [modsPath] already has is not fetched for.
/// [filing] is the character and member it is filed under, the portrait its window shows. [fetchBase] is [fetchNamedBase] but in a test.
Future<PatchBases> fetchPatchBases(
  BuildContext context,
  WidgetRef ref, {
  required PatchInstallDecision decision,
  required String modsPath,
  Map<String, String> folderNames = const {},
  PatchFiling? filing,
  @visibleForTesting NamedBaseFetcher fetchBase = fetchNamedBase,
}) async {
  final answers = decision.newMods;
  if (answers.isEmpty) return PatchBasesFetched.none;
  final loc = context.loc;
  final notify = context.notify;
  final fetched = <String, FetchedBase>{};
  final declined = <String>{};
  final failed = <String, String>{};
  final taken = <String>{};

  Future<PatchBasesRefused> refuse(String planned, FetchedBase base, PatchRefusal reason) async {
    await base.end(const UpdateDeclined());
    for (final other in fetched.values) {
      await other.end(const UpdateDeclined());
    }
    final answer = answers[planned]!;
    _log.info('a base cannot take its patch, asking again', fields: {
      'mod': planned,
      'base_mod': answer.base.modId,
      'base_file': answer.baseFile.idRow,
      'reason': reason.name,
    });
    return PatchBasesRefused({
      planned: PatchRefused(
        reason,
        answer.baseName ?? answer.base.name ?? '#${answer.base.modId}',
        file: fileDisplayName(answer.baseFile),
      ),
    });
  }

  for (final MapEntry(key: planned, value: answer) in answers.entries) {
    final name = folderNames[planned] ?? planned;
    // Asked before the download, as the import asks before its copy: the folder there is someone else's.
    if (await FileSystemEntity.type(path.join(modsPath, name), followLinks: false) != FileSystemEntityType.notFound) {
      _log.info('a new mod for a patch has a taken name, its base not fetched', fields: {'mod': name});
      taken.add(planned);
      continue;
    }
    final filed = filing?.call(planned);
    // A folder that does not exist yet, with no origin: a recorded ingest would be the patch's layout, replayed against the base's archive.
    final mod = ModInfo(
      id: name,
      name: name,
      characterId: filed?.character ?? unknownCharacterId,
      characterMember: filed?.member,
      isActive: false,
    );
    if (!context.mounted) {
      // Said here, as the fetch says its own failures: the job's result does not repeat it.
      final title = loc.t('mods.update_apply.base_window_closed_title');
      notify.error(title, body: name, characterId: mod.characterId);
      failed[planned] = title;
      continue;
    }
    final fetch = await fetchBase(
      context,
      ref,
      mod: mod,
      remoteModId: answer.base.modId!,
      file: answer.baseFile,
      patchFiles: const <String>[],
    );
    switch (fetch) {
      case BaseFetchDeclined():
        declined.add(planned);
      case BaseFetchFailed(:final title):
        failed[planned] = title;
      case final FetchedBase base:
        if (!base.ready.primary.canProceed) return refuse(planned, base, PatchRefusal.unusableBase);
        final files = decision.scan.contents[planned]?.files ?? const <String>{};
        if (placementOverBase(base.ready.primary.preview, files).needsChoice) {
          return refuse(planned, base, PatchRefusal.brokenBase);
        }
        fetched[planned] = base;
    }
  }
  return PatchBasesFetched(fetched: fetched, declined: declined, failed: failed, taken: taken);
}

/// What writing the fetched bases came to: the folders made, and a card for each one that was not, but for a base the user ended or whose fetch said its own failure.
class PatchBaseWrites {
  const PatchBaseWrites({this.made = const <String>[], this.lines = const <NotificationLines>[]});

  /// The folders made, by their final names.
  final List<String> made;

  final List<NotificationLines> lines;
}

/// Makes a new folder for each base in [bases] (`ModManagerService.importPatchOverBase`), its patch's files over it,
/// and ends each base's row: written, or failed with the reason. A name found taken, before the fetch or at the write,
/// gets its own card, as does a write that failed.
///
/// [patchLayer] is each patch's own layer by planned name: its page and file for a download, what its drop's archive told for a drop.
/// [folderNames], [hint] and [filing] are what the import is told.
Future<PatchBaseWrites> writePatchesOverBases(
  AppLocalizations loc,
  ModManagerService mods, {
  required PatchInstallDecision decision,
  required PatchBasesFetched bases,
  required ModDownload Function(String planned) patchLayer,
  required ProviderContainer container,
  Map<String, String> folderNames = const {},
  String? hint,
  PatchFiling? filing,
}) async {
  final notify = container.read(notificationsProvider.notifier);
  final made = <String>[];
  final lines = <NotificationLines>[];
  NotificationLines nameTaken(String name) => NotificationLines(
        loc.t('mods.snackbar.patch_name_taken_title'),
        loc.t('mods.snackbar.patch_name_taken_body', params: {'mod': name}),
      );
  for (final planned in bases.taken) {
    lines.add(nameTaken(folderNames[planned] ?? planned));
  }
  for (final MapEntry(key: planned, value: fetched) in bases.fetched.entries) {
    final name = folderNames[planned] ?? planned;
    final answer = decision.newMods[planned]!;
    final filed = filing?.call(planned);
    UpdateEnd end = UpdateFailed(loc.t('mods.snackbar.patch_over_base_failed_title'));
    try {
      final result = await mods.importPatchOverBase(
        name,
        base: fetched.ready.primary.preview,
        baseRecord: answer.base,
        baseFile: answer.baseFile,
        baseMd5: fetched.download.md5,
        patchSources: decision.overBase[planned]?.sources ?? const <String, String>{},
        patchLayer: patchLayer(planned),
        hint: hint,
        knownCharacter: filed?.character,
        knownMember: filed?.member,
      );
      switch (result) {
        case PatchOverBaseMade():
          made.add(name);
          end = UpdateWritten(mods: [name]);
        case PatchOverBaseNoRoom(:final shortfall):
          final message = importFailureMessage(loc, ImportFailure.notEnoughSpace, shortfall: shortfall, container: container);
          lines.add(message);
          end = UpdateFailed(message.title);
        case PatchOverBaseFailed(:final leftBehind, :final error):
          final title = loc.t(
              leftBehind ? 'mods.snackbar.patch_cleanup_failed_title' : 'mods.snackbar.patch_over_base_failed_title');
          final body = loc.t(
            leftBehind ? 'mods.snackbar.patch_cleanup_failed_body' : 'mods.snackbar.patch_over_base_failed_body',
            params: {'mod': name},
          );
          lines.add(NotificationLines(
            title,
            body,
            kind: NotificationKind.error,
            actions: [copyDetailsAction(loc, notify, title: title, body: error ?? body)],
          ));
          end = UpdateFailed(title);
        case PatchOverBaseNameTaken():
          final message = nameTaken(name);
          lines.add(message);
          end = UpdateFailed(message.title);
      }
    } finally {
      await fetched.end(end);
    }
  }
  return PatchBaseWrites(made: made, lines: lines);
}

/// Binding one library folder to one remote mod and file — the decisions, with
/// no dialog, no network and no filesystem around them.
///
/// The resolve dialog is mostly plumbing: fetch the mod's record, show a list,
/// write what came back. What is actually easy to get wrong is *what each answer
/// is allowed to claim*, and that is all here so it can be tested against real
/// captured profiles instead of clicked through.
///
/// Two locked rules govern every function below
/// (`docs/origin-tracking.md` §1 and §5):
///
/// - **Destructive paths require exact knowledge; guesses may only inform.** So
///   a suggestion carries a stated [FileMatchReason] and is never preselected —
///   the only two things that preselect are a banked-hash match (which is
///   exact) and a mod that publishes exactly one file (where there is nothing to
///   guess between).
/// - **Never-confirmed is not safe.** An `inferred` identity came from a
///   free-form text field a human typed, so confirming it here raises it to
///   [OriginConfidence.user] rather than leaving it where the backfill left it.
library;

import '../models/gamebanana/gb_file.dart';
import '../models/mod_download.dart';
import '../models/mod_origin.dart';
import '../models/origin_enums.dart';
import '../utils/gamebanana_url.dart';
import 'installed_mods_index.dart';

/// Why one file is being offered as the likely installed one.
///
/// The dialog shows this verbatim next to the row. "No silent magic" is the
/// point: a ranked list with no visible reason is indistinguishable from a
/// ranked list with a wrong reason.
enum FileMatchReason {
  /// The archive we unpacked is byte-identical to this published file. The one
  /// **exact** answer available offline — and a matching key only, never an
  /// integrity or authenticity claim.
  archiveHash,

  /// The mod folder's name matches this file's archive name.
  folderName,

  /// The newest file uploaded at or before the mod was installed. A file
  /// uploaded *after* the install cannot be the one that is installed, so the
  /// candidate is picked from the ones that could be rather than by absolute
  /// distance.
  installDate,

  /// The mod publishes exactly one file, so there is nothing to choose between.
  onlyFile,

  /// Nothing local points at this file. Still listed — the user may simply know.
  none,
}

/// One row of the resolve dialog's file list.
class ResolveCandidate {
  const ResolveCandidate(this.file, this.reason);

  final GbFile file;
  final FileMatchReason reason;

  /// Whether picking this row may be recorded at [OriginConfidence.exact].
  ///
  /// Only the hash match qualifies. Everything else is the user telling us,
  /// which is [OriginConfidence.user] — trusted, but not a claim about the
  /// bytes themselves.
  bool get isExact => reason == FileMatchReason.archiveHash;
}

/// The ranked file list plus what, if anything, may start out selected.
class FileResolution {
  const FileResolution({
    required this.candidates,
    this.preselected,
  });

  static const FileResolution empty =
      FileResolution(candidates: <ResolveCandidate>[]);

  /// Every published file, current and archived, best guess first.
  final List<ResolveCandidate> candidates;

  /// The row to start on, or null when the user must choose unaided.
  final ResolveCandidate? preselected;

  /// Whether the answer is already settled and the picker can be skipped
  /// entirely — a banked hash matched a published checksum.
  bool get isSettled => preselected?.isExact ?? false;

  bool get isEmpty => candidates.isEmpty;
}

/// Ranks a mod's published files against what is known about the local folder.
///
/// [files] is every published file, **current and archived alike** — a
/// `GbMod.allFiles`, which reads the same off a `Mod/Multi` record and a
/// profile. `GbFile.isArchived` tells the two kinds apart. Searching the
/// archived ones is not a nicety: an old local install matches a superseded
/// file far more often than the current one, so leaving them out throws away
/// the best chance of identifying what the user actually has.
///
/// Null means "the response never carried a file list", which is different
/// from `[]` ("none published"); both are simply treated as nothing to rank
/// here, since neither yields a candidate.
FileResolution rankResolveCandidates({
  required List<GbFile>? files,
  required String folderName,
  DateTime? installedAt,
  String? archiveMd5,
}) {
  final all = files ?? const <GbFile>[];
  if (all.isEmpty) return FileResolution.empty;

  final reasons = <int, FileMatchReason>{};

  // 1. The exact one, if it is there. Checked first and alone: once bytes match
  //    a published checksum, nothing weaker can improve on it.
  final banked = InstalledModsIndex.normalizeArchiveMd5(archiveMd5);
  if (banked != null) {
    for (final file in all) {
      if (InstalledModsIndex.normalizeArchiveMd5(file.md5Checksum) == banked) {
        reasons[file.idRow] = FileMatchReason.archiveHash;
        break;
      }
    }
  }

  // 2. Folder name ↔ archive name. Compared with extensions and separators
  //    stripped, because the folder is what the archive *unpacked to* rather
  //    than a copy of its name: `Ellen Swimsuit` vs `ellen_swimsuit.zip`.
  if (reasons.isEmpty) {
    final needle = _nameKey(folderName);
    if (needle.isNotEmpty) {
      for (final file in all) {
        if (_nameKey(_withoutExtension(file.file)) == needle) {
          reasons[file.idRow] = FileMatchReason.folderName;
          break;
        }
      }
    }
  }

  // 3. The newest file that already existed when the mod was installed.
  if (reasons.isEmpty && installedAt != null) {
    GbFile? best;
    for (final file in all) {
      final added = file.dateAdded;
      if (added == null || added.isAfter(installedAt)) continue;
      if (best == null || added.isAfter(best.dateAdded!)) best = file;
    }
    if (best != null) reasons[best.idRow] = FileMatchReason.installDate;
  }

  // 4. Nothing to choose between.
  //
  // **A property of the list, not a reason on a row.** The reason map is about
  // evidence and the strongest wins, so `putIfAbsent` correctly leaves a
  // hash/name/date match in place on the one file — but "there is only one file"
  // is a statement about *ambiguity*, and it stays true whatever else matched.
  // Deciding the preselect off `top.reason` alone got this exactly backwards:
  // a single-file mod was preselected only while nothing local pointed at it,
  // and stopped being preselected the moment the evidence got stronger.
  final unambiguous = all.length == 1;
  if (unambiguous) {
    reasons.putIfAbsent(all.first.idRow, () => FileMatchReason.onlyFile);
  }

  final ranked = [
    for (final file in all)
      ResolveCandidate(file, reasons[file.idRow] ?? FileMatchReason.none),
  ]..sort(_byRank);

  final top = ranked.first;
  return FileResolution(
    candidates: ranked,
    // A stated reason is a suggestion; only certainty and unambiguity preselect.
    preselected: top.reason == FileMatchReason.archiveHash || unambiguous
        ? top
        : null,
  );
}

/// Best guess first, then current files before superseded ones, then newest
/// upload first. The last two keys only order the rows nobody suggested, so the
/// list reads the way the mod page does when we know nothing.
int _byRank(ResolveCandidate a, ResolveCandidate b) {
  final byReason = a.reason.index.compareTo(b.reason.index);
  if (byReason != 0) return byReason;
  final byArchived = (a.file.isArchived ? 1 : 0) - (b.file.isArchived ? 1 : 0);
  if (byArchived != 0) return byArchived;
  final aDate = a.file.dateAdded;
  final bDate = b.file.dateAdded;
  if (aDate != null && bDate != null && aDate != bDate) {
    return bDate.compareTo(aDate);
  }
  return a.file.idRow.compareTo(b.file.idRow);
}

String _withoutExtension(String? filename) {
  if (filename == null) return '';
  final dot = filename.lastIndexOf('.');
  return dot <= 0 ? filename : filename.substring(0, dot);
}

/// Lower-cased with everything that isn't a letter or digit removed.
///
/// Deliberately not a fuzzy score. A near-match would have to be rendered as a
/// suggestion the user then rubber-stamps, and folder names in the wild
/// (`Ellen final FIXED v2`, `bikini`, `mod`) are exactly where that goes wrong.
/// Equal-after-normalising is a fact; "78% similar" is a guess wearing a number.
String _nameKey(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// The pure transforms the resolve dialog writes through.
///
/// Every one takes the block currently on disk and returns the block to write,
/// or **null meaning "don't write"** — the write path re-reads the sidecar
/// before applying these, so a decision that no longer makes sense against what
/// came back has to be able to abandon rather than clobber.
class OriginResolution {
  const OriginResolution._();

  /// Binds the folder to remote mod [modId] because the user said so.
  ///
  /// [OriginConfidence.user] and never higher: the user picking a mod page is
  /// trusted enough for a confirmed update, but it is not the same as having
  /// downloaded the file or matched its checksum, which is what `exact` means.
  ///
  /// [name] is the page's title, when the caller has the page.
  static ModOrigin bind(ModOrigin? existing, int modId, {String? name}) {
    final base = existing ??
        // Genuinely unknown for a mod that never had a block: it may have been
        // hand-copied, imported, or downloaded by an older build. The
        // least-privileged answer costs nothing, since provenance is not the
        // auto-update gate — confidence is.
        const ModOrigin(provenance: OriginProvenance.importedFolder);
    // **The bottom layer.** "Which mod is this?" is a question about what the
    // folder is, and a patch written over it does not change the answer.
    return base
        .withBase((download) => download.boundTo(
              modId: modId,
              confidence: OriginConfidence.user,
              name: name,
            ))
        .copyWith(source: gameBananaSource);
  }

  /// The layer this dialog is acting on, or null when the block no longer holds
  /// it.
  ///
  /// **Every write below re-checks it against the block as freshly read.** A
  /// file id written against a layer that has since been rebound or removed is
  /// precisely the corruption the re-read exists to prevent, and the plan a
  /// caller is holding is exactly what has gone stale in the case that matters.
  ///
  /// Always the **base** of [modId]: these answers are about what the folder
  /// is, and the same page can also be a patch on top of it.
  static ModDownload? _layer(ModOrigin? existing, int modId) =>
      existing?.downloadOf(DownloadKey.base(modId));

  /// Whether a layer above the base records [fileId]: a patch from the base's
  /// own page. Recorded on the base too, it would be one download in the stack
  /// twice, and a read keeps only the lower copy, losing the patch's record.
  static bool _heldAbove(ModOrigin existing, int fileId) =>
      existing.patches.any((patch) => patch.fileId == fileId);

  /// Records which file of the bound mod is installed.
  ///
  /// Returns null when the block is no longer bound to [modId] — the sidecar was
  /// rewritten while the dialog was open, and a `file_id` written against the
  /// wrong mod is precisely the corruption the re-read exists to prevent. Also
  /// null when a patch on the base records [file], so it is never written on
  /// the base as well; `inferFile` holds the same rule.
  ///
  /// `version` and `versionLabel` come from the two GameBanana strings that must
  /// never be conflated: `_sVersion` is a per-file version, `_sDescription` is
  /// the author's variant label ("white hair ver"). Collapsing them would make
  /// two variants of one release look like two releases. Re-picking the file on
  /// record keeps its version and label where the page's row has none
  /// ([ModDownload.withFile]).
  ///
  /// **Re-picking the file already on record never lowers its tier.** Confirming
  /// what we downloaded is [OriginConfidence.user]-grade evidence on its own, so
  /// a naive `exact ? exact : user` would take a mod we fetched ourselves and
  /// demote it to a guess — the one tier change that costs something, since
  /// `exact` records a checksum match and nothing short of another can restore
  /// it. Harmless while nothing preselected the recorded row; the moment the
  /// dialog does, pressing Save is enough.
  static ModOrigin? pickFile(
    ModOrigin? existing, {
    required int modId,
    required GbFile file,
    required bool exact,
  }) {
    final layer = _layer(existing, modId);
    if (layer == null || _heldAbove(existing!, file.idRow)) return null;
    final rePickingRecorded = layer.fileId == file.idRow;
    return existing.withDownload(
      DownloadKey.base(modId),
      (download) => download.withFile(
        file,
        confidence: exact ||
                (rePickingRecorded &&
                    download.versionConfidence == OriginConfidence.exact)
            ? OriginConfidence.exact
            // Everything weaker becomes `user`, including a re-pick of an
            // `inferred` row — the user looking at the list and choosing it is
            // exactly the confirmation that tier is waiting for.
            : OriginConfidence.user,
      ),
    );
  }

  /// Records a file the **bulk pass worked out**, rather than one the user
  /// picked off a list.
  ///
  /// Separate from [pickFile] because it claims something weaker and is allowed
  /// to do less. The user consented to a plan; they did not look at this mod's
  /// file list and recognise their download, so the tier is
  /// [OriginConfidence.inferred], which the update check caps at "possibly
  /// outdated". Writing `user` here would launder a one-line inference into the user's own testimony.
  ///
  /// Returns null — abandoning that mod's write — unless the block as freshly
  /// read still names [modId] and still has **no** version at all. It never
  /// displaces a better answer, and the guard is deliberately re-run here rather
  /// than trusted from the plan: the plan is exactly what has gone stale in the
  /// case that matters, so it would go on agreeing right up until the fresh read
  /// disagrees. Without it, a mod resolved exactly while the batch ran would be
  /// silently downgraded to a guess.
  static ModOrigin? inferFile(
    ModOrigin? existing, {
    required int modId,
    required GbFile file,
  }) {
    final layer = _layer(existing, modId);
    if (layer == null || _heldAbove(existing!, file.idRow)) return null;
    if (layer.versionConfidence != OriginConfidence.unknown) return null;
    return existing.withDownload(
      DownloadKey.base(modId),
      (download) => download.withFile(file, confidence: OriginConfidence.inferred),
    );
  }

  /// "I don't know which file — I got it around then."
  ///
  /// Records no file and no version, only a date to compare against, so the mod
  /// is flagged for anything published *after* it arrived and stays quiet about
  /// everything before. Requires zero knowledge from the user, which is what
  /// makes it the highest value-per-line answer in the dialog.
  ///
  /// [remoteCreatedAt] clamps the baseline. `installed_at` is frequently a
  /// **proxy** derived from the oldest file in the folder, and for a library
  /// placed on disk by hand (`cp -p`, the user's own 7-Zip run, a synced folder)
  /// the author's build timestamps survive and that proxy can read *years*
  /// early — leaving a baseline that predates the mod's own existence.
  ///
  /// Two things about it that are easy to over- and under-read:
  ///
  /// - **Omitting it is legitimate, not an oversight.** It comes from the mod
  ///   page, so a caller that makes no requests — the bulk "assume current"
  ///   action — cannot supply one and writes an unclamped baseline deliberately.
  ///   The update check clamps when it compares, which is the more correct home
  ///   for the rule anyway: the clamp is a fact about the mod page.
  /// - **It is a sanity floor, not a false-positive filter.** Every file a mod
  ///   publishes is at or after the mod's own creation date (checked: 32 files
  ///   across the three captured profiles, none earlier), so clamping there
  ///   excludes only the file(s) uploaded at creation. What it prevents is the
  ///   absurdity of "your install predates the mod", not a wall of flags.
  ///
  /// Returns null when no baseline can be derived at all; the caller must not
  /// offer the action in that state, since `assumed_latest` without a date is a
  /// tier that compares against nothing.
  static ModOrigin? assumeCurrent(
    ModOrigin? existing, {
    DateTime? installedAt,
    DateTime? remoteCreatedAt,
  }) {
    if (existing == null) return null;
    final observed = installedAt ?? existing.installedAt;
    final baseline = datedBaseline(observed, remoteCreatedAt);
    if (baseline == null) return null;
    return existing.copyWith(
      installedAt: existing.installedAt ?? observed,
      // Only claim a proxy when one was actually supplied. A baseline derived
      // from the mod's own creation date leaves the install date unknown, and
      // flagging that as "derived from file timestamps" would describe a value
      // that isn't there.
      installedAtIsProxy: existing.installedAt == null && observed != null
          ? true
          : existing.installedAtIsProxy,
    // **The bottom layer's baseline.** "I got this mod around then" is about
    // what the folder is; a patch written over it arrived whenever it arrived
    // and carries its own. It replaces a file on record: one answer per layer.
    ).withBase((download) => download.withDateOnly(baseline));
  }

  /// "Not from GameBanana / it's my own" — the card shows "Local" and asks for
  /// nothing about it, permanently.
  ///
  /// Deliberately the one thing that *writes* a block for a mod that had none:
  /// the don't-litter rule says an untracked mod gets no sidecar, but this is an
  /// explicit user decision and absence cannot express it — absence means "not
  /// looked at yet", which is exactly what the user is trying to stop.
  ///
  /// The remote identity is left in place rather than erased. It costs nothing
  /// (nothing reads it while tracking is off, including the installed-mods
  /// index), and it is what makes [resumeTracking] a real undo instead of a
  /// second trip through the dialog.
  static ModOrigin stopTracking(ModOrigin? existing) =>
      (existing ??
              const ModOrigin(provenance: OriginProvenance.importedFolder))
          .copyWith(tracking: OriginTracking.off);

  /// Undoes [stopTracking].
  static ModOrigin resumeTracking(ModOrigin existing) =>
      existing.copyWith(tracking: OriginTracking.auto);

  /// The date an "I don't know which file" answer compares against:
  /// [date] floored at the page's creation date [pageCreated], either alone when the other is unknown.
  /// [assumeCurrent] writes it, the update check compares with it and the tracking dialog's dated card shows it,
  /// so the three cannot disagree.
  static DateTime? datedBaseline(DateTime? date, DateTime? pageCreated) {
    if (date == null) return pageCreated;
    if (pageCreated == null) return date;
    return pageCreated.isAfter(date) ? pageCreated : date;
  }
}

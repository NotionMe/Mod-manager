/// Deciding whether one installed mod has an update — with no network, no
/// dialog and no filesystem around it.
///
/// The fetching is plumbing. What is easy to get wrong is *what the answer is
/// allowed to claim*, and two locked decisions govern every line below:
///
/// - **Update detection is heuristic, never presented as exact.** GameBanana
///   publishes no orderable version: `_sVersion` is a free-form author string
///   and is routinely null on *every* file of a mod, with the version written
///   into `_sDescription` — the field that is otherwise the *variant* marker.
///   Measured across the three captured profiles, authors use that one field
///   both ways: `Main file` / `Glow demo` / `NSFW Variants Included` are
///   variants, while `v3.4` / `v3.3` / `v3.0` are versions of one variant. So
///   no rule can separate "newer release" from "different variant" in general,
///   and this file does not pretend to. It reports what it can prove and
///   downgrades everything else to *possibly* outdated.
/// - **Guesses may inform, never drive.** A verdict resting on an identity we
///   inferred from a pasted url, or on a file id we guessed, can never be the
///   strong claim — [UpdateOutcome.updateAvailable] is reserved for evidence at
///   `user` or `exact` on **both** axes, and anything weaker is folded down to
///   [UpdateOutcome.possiblyOutdated]. See [UpdateCheck.isGuess].
///
/// The failure modes are deliberately asymmetric. A false "up to date" hides an
/// update silently and the feature simply fails; a false "possibly outdated"
/// costs the user one look at the file list and corrects itself. This file errs
/// toward flagging, the same way `assumeCurrent`'s baseline does.
///
/// **Every rule that can turn a flag *off* is a statement by the author, never
/// an inference about their habits.** There are two: `_aFileRowIds` from
/// `Mod/<id>/Updates` ("I released these files together", see [ReleaseGroups]),
/// and two still-offered files carrying an equal `_sVersion` ("these are the
/// same version"). Both are declarative and checkable. Release groups carry two
/// thresholds, and neither groups files the author did not: a file attached to
/// a post later stays grouped only within a day of the installed file, and
/// only while that file is offered. The one rule that isn't the author's is
/// about two pages whose files the app knows, see [_addonFileForAnother].
///
/// That line is deliberate and two better-performing rules were rejected to
/// hold it. Recorded because both are the obvious next idea:
///
/// - **A co-publication time window** — treat a file uploaded within an hour of
///   the installed one as a sibling. It measures *well*: taking `_aFileRowIds`
///   as ground truth across 300 ZZZ mods, a 1 h window agrees with the author's
///   own grouping on 85 of 106 known co-releases while wrongly grouping 2 of
///   277 cross-post pairs, on a flat plateau from 15 min to 2 h. It was still
///   rejected. Its unique contribution over the two rules above is 99 pairs,
///   and every one of those rests solely on "authors don't upload twice in a
///   session for different reasons" — which a single hotfix published minutes
///   after a broken file breaks, in the **silent** direction. Nothing in the
///   data can confirm that assumption, only fail to contradict it.
/// - **"A file that already existed when you installed cannot be an update"** —
///   causal rather than statistical, threshold-free, and it kills every
///   remaining false positive on a real library outright. It rests on
///   `installed_at`, which is a **proxy** derived from file mtimes for anything
///   not installed by this build. A plain `cp -r` of a mods folder resets every
///   mtime to the copy time; the proxy then reads *late*, every published file
///   predates it, and the whole feature goes quiet with no way for the user to
///   notice. That is the exact hazard `docs/origin-tracking.md` §3 already
///   names as the reason the proxy uses the oldest contained file rather than
///   the folder's own mtime, which every `.ini` edit moves later. A suppression
///   built on that date reintroduces it.
///
/// The residue is a small number of soft "possibly outdated" marks on variants
/// the author gave no machine-readable way to distinguish. That is what
/// `updates_dismissed_until` is for: one click, permanent, and the mark returns
/// only if something genuinely newer appears.
library;

import 'package:flutter/foundation.dart' show listEquals;

import '../models/gamebanana/gb_file.dart';
import '../models/gamebanana/gb_mod.dart';
import '../models/gamebanana/gb_update.dart';
import '../models/mod_download.dart';
import '../models/mod_origin.dart';
import '../models/origin_enums.dart';
import 'addons/addon_catalog.dart';
import 'installed_mods_index.dart';
import 'origin_resolution.dart' show OriginResolution;

/// Which files a mod's author published **together**, from its update feed.
///
/// The one authoritative signal in this file. Everything else compares strings
/// and dates the author never meant as a version; this is the author saying "I
/// shipped these two at once", which settles the question those comparisons
/// cannot: *is this newer file a new version of mine, or the other variant of
/// mine?*
///
/// Both false positives found on a real library were exactly that — an
/// `SFW Variants Only` install with an `NSFW Variants Included` published
/// ninety seconds later, and a mod that shipped three proportion variants in
/// one post. Under this rule both go quiet.
///
/// **Not every file of a post is released with the others.** Authors also
/// attach a new version to an old post by editing it, usually deleting the old
/// file (mod 715645 put 1.2.2 into its 1.2.1 post sixteen days later). So two
/// files of one post are released together only when either holds:
///
/// 1. both were there when the post went up: each was uploaded no later than
///    [announcedSlack] after the post, or has no record in the post's own
///    `_aFiles` (the page no longer lists it, so its date is unknown); or
/// 2. the installed file is still offered, and both were uploaded within
///    [offeredWindow] of each other. That keeps a variant attached shortly
///    after posting from flagging. It is off for an archived install, so a
///    replacement attached within a day is not hidden; a deleted install has
///    no date and never reaches it.
///
/// Neither threshold groups files the post does not hold, so neither can hide
/// more than reading the whole post as one release does. A post with no date,
/// or with no embedded file records, groups all its files.
///
/// Absent groups mean *no suppression*, never a suppressed flag: a mod with no
/// update posts, or whose relevant post has scrolled off the feed's first page,
/// simply gets the unrefined verdict. That is the safe direction — the rule can
/// only ever remove a flag it can prove wrong.
class ReleaseGroups {
  const ReleaseGroups._(this._posts);

  static const ReleaseGroups empty = ReleaseGroups._(<_ReleasePost>[]);

  /// How long after a post a file still counts as published with it. Measured:
  /// mod 638693's likely replacement came 16 minutes after its post, so this
  /// must not grow. A re-upload sooner than this stays grouped with the file it replaced
  /// (mod 750357's, 7 minutes after its post).
  static const Duration announcedSlack = Duration(minutes: 15);

  /// How far apart two files of one post may be uploaded and stay together
  /// while the installed file is still offered. Measured: companions attached
  /// after a post came up to 10 hours after their siblings.
  static const Duration offeredWindow = Duration(hours: 24);

  factory ReleaseGroups.fromUpdates(Iterable<GbUpdate> updates) =>
      ReleaseGroups._([
        for (final update in updates)
          if (update.fileRowIds.length > 1) _ReleasePost.of(update),
      ]);

  final List<_ReleasePost> _posts;

  bool get isEmpty => _posts.isEmpty;

  /// Whether [other] was released together with [installed] in some post.
  /// [installedOffered] is whether the mod page still offers [installed].
  bool sameRelease(int installed, int other, {required bool installedOffered}) {
    if (installed == other) return true;
    for (final post in _posts) {
      if (post.together(installed, other, installedOffered: installedOffered)) {
        return true;
      }
    }
    return false;
  }
}

/// One update post's files, with the upload dates its own `_aFiles` carries.
class _ReleasePost {
  const _ReleasePost(this.fileIds, this.postedAt, this.uploadedAt);

  factory _ReleasePost.of(GbUpdate update) => _ReleasePost(
        update.fileRowIds,
        update.dateAdded,
        {
          for (final file in update.files)
            file.idRow: ?file.dateAdded,
        },
      );

  final Set<int> fileIds;
  final DateTime? postedAt;

  /// Only files the page still lists have a record, so a deleted one is absent.
  final Map<int, DateTime> uploadedAt;

  bool _announced(int id) {
    final posted = postedAt;
    final at = uploadedAt[id];
    if (posted == null || at == null) return true;
    return !at.isAfter(posted.add(ReleaseGroups.announcedSlack));
  }

  bool together(int a, int b, {required bool installedOffered}) {
    if (!fileIds.contains(a) || !fileIds.contains(b)) return false;
    if (_announced(a) && _announced(b)) return true;
    if (!installedOffered) return false;
    final atA = uploadedAt[a];
    final atB = uploadedAt[b];
    return atA != null &&
        atB != null &&
        atA.difference(atB).abs() <= ReleaseGroups.offeredWindow;
  }
}

/// The single thing an update check concludes about one mod.
enum UpdateOutcome {
  /// The user declared this mod their own. Not checked, and never will be.
  trackingOff,

  /// No remote identity, so there is nothing to check it against. The resolve
  /// dialog is the fix, not this.
  untracked,

  /// The mod page is private, trashed, or withheld by a hold stricter than a
  /// softhold. Read from the remote's own flags rather than inferred from a
  /// status code.
  sourceGone,

  /// The response carried no current file list, so nothing may be concluded.
  /// Distinct from "no update": silence is not evidence.
  indeterminate,

  /// Identity is known and the installed file is not, and nothing local
  /// identifies it. We could ask what this mod publishes but could not judge
  /// the answer — one pass through the resolve dialog fixes it.
  versionUnknown,

  /// Nothing has been published that could be newer than what is installed.
  upToDate,

  /// The folder holds a **patch** and the origin block names the patch's page,
  /// so nothing here is a statement about the mod the folder actually contains.
  ///
  /// Distinct from [upToDate] for the reason [indeterminate] is: the patch
  /// genuinely has no newer file, and saying so would be true about the page we
  /// asked and false about the folder the user is looking at. Distinct from
  /// [indeterminate] because the cause is ours to explain rather than the
  /// server's silence — and the remedy is different.
  tracksPatchOnly,

  /// Something newer exists, but which file it corresponds to — or whether the
  /// installed file is even what we think it is — is a guess. The strongest
  /// claim available for anything short of confirmed evidence.
  possiblyOutdated,

  /// The installed file has been superseded, or a newer file carrying the same
  /// variant label has been published. Confirmed evidence on both axes.
  updateAvailable,
}

/// How the check decided which file is installed.
enum InstalledFileEvidence {
  /// The origin block names a `file_id`.
  recorded,

  /// The banked archive md5 matched a published checksum. Exact — and a
  /// **matching key, never an integrity claim**.
  archiveHash,

  /// Nothing identified it.
  none,
}

/// What one mod's update check concluded.
class UpdateCheck {
  const UpdateCheck({
    required this.outcome,
    this.installedFile,
    this.candidate,
    this.evidence = InstalledFileEvidence.none,
    this.isGuess = false,
    this.isObsolete = false,
    this.comparedAgainst,
    this.newestListed,
    this.dismissed = false,
    this.newerFiles = const <GbFile>[],
    this.candidateMatchesVariant = false,
    this.subject,
    this.layers = const <DownloadCheck>[],
  });

  /// The same evidence under a different verdict.
  ///
  /// Narrow on purpose rather than a general `copyWith`: the one caller
  /// downgrades [UpdateOutcome.upToDate] for a patch-shaped folder, and
  /// everything else it found — which file is installed, what evidence named
  /// it — is still true and still worth showing.
  UpdateCheck withOutcome(UpdateOutcome next) => UpdateCheck(
        outcome: next,
        installedFile: installedFile,
        candidate: candidate,
        evidence: evidence,
        isGuess: isGuess,
        isObsolete: isObsolete,
        comparedAgainst: comparedAgainst,
        newestListed: newestListed,
        dismissed: dismissed,
        newerFiles: newerFiles,
        candidateMatchesVariant: candidateMatchesVariant,
        subject: subject,
        layers: layers,
      );

  /// The same verdict, re-attributed to the layer [key] names and carrying
  /// every layer's own.
  ///
  /// Used only by [foldDownloads], where the winning layer's fields become the
  /// folder's.
  UpdateCheck asSubject(DownloadKey? key, List<DownloadCheck> others) =>
      UpdateCheck(
        outcome: outcome,
        installedFile: installedFile,
        candidate: candidate,
        evidence: evidence,
        isGuess: isGuess,
        isObsolete: isObsolete,
        comparedAgainst: comparedAgainst,
        newestListed: newestListed,
        dismissed: dismissed,
        newerFiles: newerFiles,
        candidateMatchesVariant: candidateMatchesVariant,
        subject: key,
        layers: others,
      );

  final UpdateOutcome outcome;

  /// The published record of what is installed, when the check could find one.
  ///
  /// Null does not mean "not installed" — a recorded `file_id` that no longer
  /// appears on the mod page is exactly the [UpdateOutcome.updateAvailable]
  /// case, and there is no record left to point at.
  final GbFile? installedFile;

  /// The file being offered as the update, when one could be named.
  ///
  /// Null alongside [UpdateOutcome.updateAvailable] is a real state and not an
  /// oversight: the installed file is definitely gone, but the mod publishes
  /// several current files and none is identifiable as its successor. The
  /// honest thing then is "pick one", not a guess dressed as an answer.
  final GbFile? candidate;

  /// **Every** file this check considered a possible update, newest first, with
  /// [candidate] among them when there is one.
  ///
  /// Carried because naming a single file is the wrong shape for the mods this
  /// feature actually meets. A ZZZ mod routinely ships an SFW and an NSFW build
  /// together, and the pair the check has to choose between is exactly the pair
  /// the *user* is best placed to choose between — they know which one they
  /// installed and why. Reporting only the winner hides the choice; reporting
  /// the list, and saying which one we would pick and on what grounds, leaves
  /// the decision with them.
  ///
  /// Already filtered by every suppression, so a co-released sibling or a file
  /// stamped with the installed version never appears here.
  final List<GbFile> newerFiles;

  /// Whether [candidate] was chosen because it carries the **same variant
  /// label** as the installed file, rather than merely being the newest thing
  /// published.
  ///
  /// The difference is the whole reason to show a list: "this is the new build
  /// of *your* variant" is a real match, while "this is the newest file" is a
  /// fallback that may well be somebody else's variant.
  final bool candidateMatchesVariant;

  final InstalledFileEvidence evidence;

  /// Whether the conclusion rests on something weaker than confirmed evidence,
  /// on **either** axis.
  ///
  /// An `inferred` identity came from a free-form text field a human typed and
  /// may name an entirely different mod; an `assumed_latest` version is the
  /// user having said "I don't know which file". Either makes the whole verdict
  /// a suggestion, which is why this also caps [outcome] at
  /// [UpdateOutcome.possiblyOutdated].
  final bool isGuess;

  /// `_bIsObsolete` — the author flagged the mod superseded. **Orthogonal to
  /// [outcome]**: the mod still exists and still downloads, and an obsolete mod
  /// can be perfectly up to date. It wants its own wording, never
  /// [UpdateOutcome.sourceGone]'s.
  final bool isObsolete;

  /// The date the check compared against, for the UI to quote.
  ///
  /// The installed file's upload date on the file-identified path, or the
  /// clamped baseline on the `assumed_latest` one. Worth surfacing because on
  /// the second path it is frequently *not* the stored baseline — see the clamp
  /// in [checkForUpdate].
  final DateTime? comparedAgainst;

  /// The upload date of the newest file the mod page lists, set only where the finding has no date of its own: the
  /// installed file was taken down and no file left can replace it. What a dismissal covers there.
  final DateTime? newestListed;

  /// **Which download the fields above describe** — the layer that won the fold.
  ///
  /// A mixed folder is checked against every mod page it holds and the card
  /// still shows one verdict, so the top-level fields carry the winner's. Null
  /// only where nothing was asked at all (untracked, `tracking: off`, no
  /// identity). Without this the UI would render a verdict about one mod under
  /// the name of another.
  ///
  /// A key rather than a mod id: a page can be the base and a patch of one
  /// folder at once, and the id alone would name both.
  final DownloadKey? subject;

  /// The page [subject] names, for a reader that needs only the page.
  int? get subjectModId => subject?.modId;

  /// **Every layer's own verdict**, bottom of the stack first.
  ///
  /// The card folds to one state; the dialog shows all of them. Empty for a
  /// folder with nothing to ask about, and — for an ordinary one-download mod —
  /// holding the single layer whose verdict this already is.
  ///
  /// The base's answer is in here like any other, which is the whole reason the
  /// stack replaced the old primary-plus-companions shape: under that model the
  /// fold discarded exactly one verdict, and a folder whose patch had the update
  /// could say nothing at all about the mod it patched.
  final List<DownloadCheck> layers;

  /// The bottom of the stack's own verdict, or null when it has none: a base with no page is left out of [layers], and
  /// the first one in there is then a patch.
  DownloadCheck? get baseLayer {
    for (final layer in layers) {
      if (layer.key?.role == DownloadRole.base) return layer;
    }
    return null;
  }

  /// The user has seen this much and said "not this one".
  ///
  /// The verdict is **kept**, not rewritten: the dialog still shows what is
  /// published, because "there is an update and you dismissed it" and "there is
  /// nothing new" are different facts and the user is entitled to change their
  /// mind. Only [hasUpdate] — the badge — goes quiet.
  final bool dismissed;

  /// Whether the card should say something. The three "we couldn't look"
  /// outcomes are the origin status slot's business, not this one's.
  bool get hasUpdate =>
      !dismissed &&
      (outcome == UpdateOutcome.updateAvailable ||
          outcome == UpdateOutcome.possiblyOutdated);

  /// Whether the check compared by a date rather than by a file: a mod marked as current, or the layer that won the fold
  /// in a folder whose base is.
  bool get comparedByDate =>
      installedFile == null && evidence == InstalledFileEvidence.none && comparedAgainst != null;

  /// Whether the check found the file on record gone from its page: an update verdict with no installed file that was
  /// not compared by date. A quiet verdict (tracking off, the page gone, no file list, a patch's page only) never
  /// looked for the file, so it never says this.
  bool get installedFileGone =>
      installedFile == null &&
      !comparedByDate &&
      (outcome == UpdateOutcome.updateAvailable || outcome == UpdateOutcome.possiblyOutdated);

  /// What a dismissal would have to cover to silence this verdict — the date of
  /// the newest thing it is reporting.
  ///
  /// Read by the dialog's "ignore this update", so the dismissal is written from
  /// the same value the check compared, rather than from "now": a mod page can
  /// publish something between the check and the press, and dismissing to `now`
  /// would swallow it unseen.
  ///
  /// **The newest of [newerFiles], not the candidate's date**, and the two come
  /// apart exactly where the label rule is doing its job: when your variant's
  /// successor is *older* than some other file on the page, the candidate is
  /// deliberately not the newest thing listed. Keyed on the candidate, a
  /// dismissal then left every later file silenced while claiming — in this
  /// doc and in the user-facing copy — that anything newer would speak up
  /// again. The user was shown the whole list and ignored the whole finding, so
  /// the dismissal covers the whole list.
  DateTime? get dismissableUpTo {
    DateTime? newest;
    for (final file in newerFiles) {
      final date = file.dateAdded;
      if (date == null) continue;
      if (newest == null || date.isAfter(newest)) newest = date;
    }
    return newest ?? candidate?.dateAdded ?? comparedAgainst ?? newestListed;
  }

  /// The same verdict with [dismissed] flipped.
  ///
  /// Exists so a surface that has *already* got a verdict can reflect the user
  /// ignoring it without re-deriving one. That is not a shortcut: the dialog
  /// opened from a card badge never fetches a mod page (the bulk pass already
  /// answered), so it has no `GbMod` to fold against — and re-folding was
  /// silently producing nothing there, leaving the badge, the toolbar count and
  /// the dialog all showing the pre-dismissal state after a write that had
  /// actually succeeded.
  UpdateCheck asDismissed(bool value) => UpdateCheck(
        outcome: outcome,
        installedFile: installedFile,
        candidate: candidate,
        newerFiles: newerFiles,
        candidateMatchesVariant: candidateMatchesVariant,
        evidence: evidence,
        isGuess: isGuess,
        isObsolete: isObsolete,
        comparedAgainst: comparedAgainst,
        newestListed: newestListed,
        dismissed: value,
        subject: subject,
        layers: layers,
      );
}

/// One layer of the stack and its own verdict, kept beside the folded one.
class DownloadCheck {
  const DownloadCheck({
    required this.download,
    required this.key,
    required this.check,
  });

  final ModDownload download;

  /// Which layer this is: the key its position gave it when the check ran.
  final DownloadKey? key;
  final UpdateCheck check;
}

/// The verdict for a mod **no request could improve on**, or null when a mod
/// page is needed.
///
/// One copy of the rule, because three callers need it and they must agree:
/// [checkForUpdate] starts here, the bulk pass uses it to decide which mods to
/// spend a request on, and the per-mod dialog uses it to avoid opening with a
/// spinner over a question that has an offline answer.
///
/// Order matters. "Not from GameBanana / it's my own" is checked **before**
/// identity, the same precedence the status slot uses: an id worked out from a
/// link that was wrong must not talk the user out of a decision they made.
UpdateCheck? verdictWithoutAsking(ModOrigin? origin) {
  if (origin == null) {
    return const UpdateCheck(outcome: UpdateOutcome.untracked);
  }
  if (origin.tracking == OriginTracking.off) {
    return const UpdateCheck(outcome: UpdateOutcome.trackingOff);
  }
  if (!origin.hasIdentity) {
    return const UpdateCheck(outcome: UpdateOutcome.untracked);
  }
  return null;
}

/// Compares one mod's origin block against what its mod page publishes now.
///
/// [remote] must carry a **current** file list (`_aFiles`); with none the answer
/// is [UpdateOutcome.indeterminate] rather than "no update", since a response
/// that was never asked for files says nothing about whether any exist.
///
/// Both response shapes are handled without the caller having to say which:
/// `ProfilePage` splits current and superseded files across `_aFiles` and
/// `_aArchivedFiles`, while `Mod/Multi` returns the **union** under `_aFiles`.
/// `_bIsArchived` is the authority in both, which is what [GbMod.currentFiles]
/// reads.
/// [companionRemotes] and [companionReleases] are keyed by remote mod id and
/// supply the records for the folder's *other* downloads. **A caller that omits
/// one for a companion the block names gets [UpdateOutcome.indeterminate]**,
/// never a clean bill — see [foldDownloads]. A download with no mod id names
/// no page, needs no record, and is left out of the verdict.
UpdateCheck checkForUpdate({
  required ModOrigin? origin,
  required GbMod remote,
  ReleaseGroups releases = ReleaseGroups.empty,
  Map<int, GbMod> companionRemotes = const <int, GbMod>{},
  Map<int, ReleaseGroups> companionReleases = const <int, ReleaseGroups>{},
}) {
  // "It's my own" and "no identity at all" are answers about the **folder**,
  // and they short-circuit before a single layer is consulted. That is the
  // folder-level mute doing its job, and it is why no layer carries a
  // `tracking` of its own.
  if (verdictWithoutAsking(origin) case final settled?) return settled;

  // **One judgement per layer, and [remote] is the bottom one's.** The caller
  // fetched that page to get here; the rest arrive through the maps. Nothing
  // here privileges the bottom layer beyond that — it is judged by the same
  // function as everything above it.
  //
  // **A layer with no mod page is left out**, as a patch dragged in from a
  // local folder is: there is nothing to ask about it, so the folder reads what
  // its other layers say, as a Local mod is left out of the library's checks.
  //
  // **A page that is both the base and a patch is asked once**: both layers
  // read [remote], and each compares its own file against it.
  final stack = origin!.downloads;
  final layers = <DownloadCheck>[
    for (var i = 0; i < stack.length; i++)
      if (stack[i].hasIdentity)
        DownloadCheck(
          download: stack[i],
          key: origin.keyAt(i),
          check: _judgeLayer(
            download: stack[i],
            others: [
              for (var j = 0; j < stack.length; j++)
                if (j != i) stack[j],
            ],
            remote: stack[i].modId == origin.base?.modId
                ? remote
                : companionRemotes[stack[i].modId],
            releases: stack[i].modId == origin.base?.modId
                ? releases
                : (companionReleases[stack[i].modId] ?? ReleaseGroups.empty),
            patchShaped: origin.needsBase,
          ),
        ),
  ];

  return foldDownloads(layers);
}

/// The files of [remote] that belong to **another layer** of the folder, and so
/// are never an update to [download].
///
/// Two kinds, both statements of fact rather than guesses:
///
/// - **A file another layer records**: it is installed already. Without this a
///   base and a patch from one page flag each other, since the patch's file is
///   usually the newer upload.
/// - **A file carrying another same-page layer's variant label and not this
///   layer's**: the author named it that layer's.
///
/// Any other newer file stays a candidate under every layer of the page, which
/// is the safe direction: a false "possibly outdated" costs one look.
bool Function(GbFile) _heldElsewhere({
  required ModDownload download,
  required List<ModDownload> others,
  required List<GbFile> all,
  required String? label,
}) {
  final held = <int>{
    for (final other in others)
      ?other.fileId,
  };
  final labels = <String>{
    for (final other in others)
      if (other.modId != null && other.modId == download.modId)
        ?_labelKey(other.versionLabel) ??
                _labelKey(_fileById(all, other.fileId)?.description),
  };
  return (file) {
    if (held.contains(file.idRow)) return true;
    final key = _labelKey(file.description);
    return key != null && key != label && labels.contains(key);
  };
}

/// The addon's own file on the page of RabbitFX or Censor Remover, when
/// [download] is known to be another file of that page, such as a demo.
///
/// It is never an update to that one: written over a demo, it would be a second
/// RabbitFX, which crashes the game.
///
/// What is installed is known by its entry on the page, [installed], or by the
/// name on record once the page no longer lists it. Either one can say that it
/// is the addon's own, since an author may describe an old file otherwise later.
/// With neither, nothing is ruled out.
bool Function(GbFile) _addonFileForAnother({
  required ModDownload download,
  required GbFile? installed,
}) {
  bool never(GbFile file) => false;
  final addon = addonOfPage(download.modId);
  if (addon == null) return never;
  bool isOwn(String? name, String? description) =>
      isAddonFile(addon, name: name, description: description);

  final recordedName = download.fileId == null ? null : download.fileName;
  if (installed?.file == null && recordedName == null) return never;
  if (isOwn(installed?.file, installed?.description) ||
      isOwn(recordedName, download.versionLabel)) {
    return never;
  }
  return (file) => isOwn(file.file, file.description);
}

GbFile? _fileById(List<GbFile> files, int? id) {
  if (id == null) return null;
  for (final file in files) {
    if (file.idRow == id) return file;
  }
  return null;
}

/// One layer with a mod page, judged. Every such layer goes through here,
/// including the bottom.
///
/// **Never fetched is not "nothing new".** A null [remote] is silence, and
/// silence is not evidence — the same rule this file applies to a response that
/// carried no file list. Reporting clean because we only looked at part of the
/// folder is precisely the false clean the whole feature exists to remove.
///
/// [patchShaped] downgrades a clean bill on a folder whose base is missing —
/// see the note at the call site.
UpdateCheck _judgeLayer({
  required ModDownload download,
  required List<ModDownload> others,
  required GbMod? remote,
  required ReleaseGroups releases,
  required bool patchShaped,
}) {
  if (remote == null) {
    return const UpdateCheck(outcome: UpdateOutcome.indeterminate);
  }
  final judged = _judgeDownload(
    download: download,
    others: others,
    remote: remote,
    releases: releases,
  );

  // **A patch whose base is missing may not be called up to date.** The record
  // names the patch's page, so "nothing newer" is true about the page we asked
  // and says nothing about the mod the folder is supposed to contain — the
  // false clean this feature cannot afford (`docs/update-checks.md` §1).
  //
  // Only that verdict is downgraded. A patch with a genuine new release is
  // still [UpdateOutcome.updateAvailable] and that is a real finding; a folder
  // whose base *has* been named gets a real answer about every layer instead of
  // this admission.
  if (patchShaped && judged.outcome == UpdateOutcome.upToDate) {
    return judged.withOutcome(UpdateOutcome.tracksPatchOnly);
  }
  return judged;
}

/// Most actionable first. The fold reports the first outcome any identity
/// reached, so `upToDate` is only claimed when every one of them agrees, an
/// ignored finding counting as up to date.
///
/// The order is the file's existing asymmetry applied across identities: a
/// false "up to date" hides an update silently and the feature fails, while a
/// false "possibly outdated" costs one look at a file list.
const List<UpdateOutcome> _foldOrder = <UpdateOutcome>[
  UpdateOutcome.updateAvailable,
  UpdateOutcome.possiblyOutdated,
  UpdateOutcome.versionUnknown,
  UpdateOutcome.tracksPatchOnly,
  UpdateOutcome.indeterminate,
  UpdateOutcome.sourceGone,
  UpdateOutcome.upToDate,
];

/// Collapses a folder's layers into the one verdict its card can show.
///
/// **The winner's fields become the folder's**, which is load-bearing rather
/// than convenient: every consumer reads `candidate` and `newerFiles`, and
/// [UpdateCheck.dismissableUpTo] is computed from the latter. An outcome taken
/// from one layer sitting on top of another's file list would illustrate a
/// verdict about one mod with another's files — and would write a dismissal
/// cutoff derived from the wrong mod's dates.
///
/// **A live finding beats a dismissed stronger one.** Ranking by outcome alone
/// picks a dismissed `updateAvailable` and then reports `hasUpdate: false`,
/// leaving a folder with a real update on another layer rendering as though it
/// had none. A dismissal is a statement about one page's releases, so it
/// disqualifies that layer from winning rather than the whole folder.
///
/// **A dismissed finding counts as up to date** against the other layers: one
/// that couldn't be checked, or whose page is gone, wins over it. It ranks just
/// above a plain clean bill, so a folder with nothing else to say keeps the
/// finding the user ignored as its subject.
///
/// **Every layer's verdict is kept** on the result, the winner included — the
/// dialog reports on all of them, and nothing here is discarded.
UpdateCheck foldDownloads(List<DownloadCheck> layers) {
  if (layers.isEmpty) {
    return const UpdateCheck(outcome: UpdateOutcome.untracked);
  }
  if (layers.length == 1) {
    return layers.single.check.asSubject(layers.single.key, layers);
  }

  bool isFinding(UpdateOutcome outcome) =>
      outcome == UpdateOutcome.updateAvailable || outcome == UpdateOutcome.possiblyOutdated;
  final ranks = <bool Function(UpdateCheck)>[
    for (final outcome in _foldOrder)
      if (isFinding(outcome))
        (check) => check.outcome == outcome && check.hasUpdate
      else if (outcome == UpdateOutcome.upToDate) ...[
        for (final ignored in _foldOrder.where(isFinding))
          (check) => check.outcome == ignored && check.dismissed,
        (check) => check.outcome == outcome,
      ] else
        (check) => check.outcome == outcome,
  ];

  DownloadCheck? best;
  for (final rank in ranks) {
    for (final candidate in layers) {
      if (!rank(candidate.check)) continue;
      best = candidate;
      break;
    }
    if (best != null) break;
  }

  final winner = best ?? layers.first;
  return winner.check.asSubject(winner.key, layers);
}

/// Applies a dismissal to one identity's verdict and folds the folder again,
/// with no mod page in hand: what the update dialog and the History tab of the
/// mod's page store after writing or taking back a dismissal.
///
/// [subject] names the layer the user pressed; a folder with one layer has no
/// other. The layer's own verdict changes with the folder's, since an update
/// run reads the layer's ([layerVerdict]).
///
/// **Re-folded rather than patched in place**, because a dismissal can change
/// which layer wins: a live finding beats a dismissed stronger one, so
/// silencing the winner has to let another layer through.
UpdateCheck refoldDismissal(UpdateCheck folded, DownloadKey? subject, bool dismissed) {
  if (folded.layers.isEmpty) return folded.asDismissed(dismissed);
  final only = folded.layers.length == 1;
  return foldDownloads([
    for (final layer in folded.layers)
      DownloadCheck(
        download: layer.download,
        key: layer.key,
        check: only || layer.key == subject ? layer.check.asDismissed(dismissed) : layer.check,
      ),
  ]);
}

/// [folded] with the base's comparison taken back, as when the base's file is no longer known: it then asks which
/// file instead, and the folder is folded again. Null for a folder of the base alone, which has no other verdict left
/// to show.
///
/// The base is the layer with the base role ([UpdateCheck.baseLayer]). A base whose page was found gone or couldn't be
/// compared keeps that verdict, which no file would change, in a folder of one layer too. A folder whose base has no
/// page has no base verdict to take back, so it stays as it is.
UpdateCheck? forgetBaseVerdict(UpdateCheck folded) {
  bool lasting(UpdateOutcome outcome) => outcome == UpdateOutcome.sourceGone || outcome == UpdateOutcome.indeterminate;
  if (folded.layers.isEmpty) return lasting(folded.outcome) ? folded : null;
  final base = folded.baseLayer;
  if (base == null) return folded;
  if (folded.layers.length < 2) return lasting(folded.outcome) ? folded : null;
  final kept = lasting(base.check.outcome) ? base.check : const UpdateCheck(outcome: UpdateOutcome.versionUnknown);
  final forgotten = DownloadCheck(download: base.download, key: base.key, check: kept);
  return foldDownloads([for (final layer in folded.layers) layer == base ? forgotten : layer]);
}

/// The comparison itself, for **one** download against **one** mod page.
///
/// Takes a layer rather than a folder, which is what makes it the same code for
/// every download in the stack: every field it reads — the file id, the version,
/// both confidences, the banked hash, the baseline, the dismissal — is a fact
/// about one download, and the folder-level ones were never consulted here.
///
/// [others] are the folder's other layers: a file one of them holds or is named
/// for is never this layer's update ([_heldElsewhere]).
UpdateCheck _judgeDownload({
  required ModDownload download,
  required GbMod remote,
  List<ModDownload> others = const <ModDownload>[],
  ReleaseGroups releases = ReleaseGroups.empty,
}) {
  if (remote.isRemoteMissing) {
    return UpdateCheck(
      outcome: UpdateOutcome.sourceGone,
      isObsolete: remote.isObsolete,
    );
  }

  final current = remote.currentFiles;
  if (current == null || current.isEmpty) {
    return UpdateCheck(
      outcome: UpdateOutcome.indeterminate,
      isObsolete: remote.isObsolete,
    );
  }
  final all = remote.allFiles ?? current;

  // Identity is a guess unless the user confirmed it or we downloaded the mod.
  // It caps the verdict on its own: binding the wrong mod page means every
  // file below belongs to a mod the user does not own.
  final identityConfirmed = _isConfirmed(download.modIdConfidence);

  // "I don't know which file" is the user's answer for this layer,
  // so a banked hash does not overrule it: the layer is judged against its date.
  final dated = download.fileId == null &&
      download.versionConfidence == OriginConfidence.assumedLatest &&
      download.baselineRemoteDate != null;
  final installed = dated
      ? const _Installed(null, InstalledFileEvidence.none)
      : _findInstalledFile(download, all);
  final heldElsewhere = _heldElsewhere(
    download: download,
    others: others,
    all: all,
    label: _labelKey(download.versionLabel) ??
        _labelKey(installed.file?.description),
  );
  final forAnother = _addonFileForAnother(download: download, installed: installed.file);
  final mine = [
    for (final file in current)
      if (!heldElsewhere(file) && !forAnother(file)) file,
  ];
  if (installed.evidence != InstalledFileEvidence.none ||
      download.fileId != null) {
    return _withDismissal(
      download,
      _judgeAgainstFile(
        download: download,
        remote: remote,
        current: current,
        candidates: mine,
        installed: installed,
        identityConfirmed: identityConfirmed,
        releases: releases,
      ),
    );
  }

  if (download.versionConfidence == OriginConfidence.assumedLatest &&
      download.baselineRemoteDate != null) {
    return _withDismissal(
      download,
      _judgeAgainstBaseline(
        download: download,
        remote: remote,
        current: mine,
      ),
    );
  }

  return UpdateCheck(
    outcome: UpdateOutcome.versionUnknown,
    isObsolete: remote.isObsolete,
  );
}

/// The verdict [check], a folder's, holds about its [layer]: that layer's own, or the folder's when it is about that
/// layer or has no per-layer breakdown. Null when there is no check or it says nothing about the layer.
UpdateCheck? layerVerdict(UpdateCheck? check, DownloadKey layer) {
  if (check == null) return null;
  for (final own in check.layers) {
    if (own.key == layer) return own.check;
  }
  return check.layers.isEmpty || check.subject == layer ? check : null;
}

/// What `updates_dismissed_until` becomes once [taken] has been written over
/// the folder, given the files the dialog [listed] beside it.
///
/// Null clears it: [taken] is the newest thing listed, so nothing was passed
/// over and a kept dismissal would silence the next release. Otherwise the
/// files above the pick were seen and passed over, which is exactly what a
/// dismissal records, so it lands on the newest date listed — the same value
/// the Ignore button writes ([UpdateCheck.dismissableUpTo]). Without it the
/// next check finds those files "newer at all" and reports the update the user
/// just declined.
///
/// A pick or a list with no date cannot be shown to have passed anything over,
/// so it clears — erring toward flagging, as every dismissal rule does.
DateTime? dismissalAfterTaking(GbFile taken, Iterable<GbFile> listed) {
  final takenDate = taken.dateAdded;
  if (takenDate == null) return null;
  DateTime? newest;
  for (final file in listed) {
    final date = file.dateAdded;
    if (date == null) continue;
    if (newest == null || date.isAfter(newest)) newest = date;
  }
  if (newest == null || !newest.isAfter(takenDate)) return null;
  return newest;
}

/// The folder's verdict once [taken], a file [before] listed for its [layer], was written there and recorded in [origin], so the mod still reads as checked.
///
/// It says what the next check would: up to date, or ignored when the record holds a dismissal, since a pick below the newest file passed the rest over.
/// Null when that can't be told from what is in hand: [before] never listed the file, the write changed which layers the folder has, or another layer still has an update of its own.
UpdateCheck? verdictAfterTaking(
  UpdateCheck before, {
  required DownloadKey layer,
  required GbFile taken,
  required ModOrigin origin,
}) {
  final recorded = origin.downloadOf(layer);
  final asked = before.layers.where((own) => own.key == layer).firstOrNull;
  if (recorded == null || asked == null || recorded.fileId != taken.idRow) return null;
  if (!asked.check.newerFiles.any((file) => file.idRow == taken.idRow)) return null;
  final keysNow = [for (var i = 0; i < origin.downloads.length; i++) ?origin.keyAt(i)];
  if (!listEquals(keysNow, [for (final own in before.layers) own.key])) return null;

  final takenAt = taken.dateAdded;
  final passedOver = recorded.updatesDismissedUntil == null || takenAt == null
      ? const <GbFile>[]
      : [for (final file in asked.check.newerFiles) if (file.dateAdded?.isAfter(takenAt) ?? false) file];
  final settled = UpdateCheck(
    outcome: passedOver.isEmpty ? UpdateOutcome.upToDate : UpdateOutcome.possiblyOutdated,
    installedFile: taken,
    evidence: InstalledFileEvidence.recorded,
    isGuess: !_isConfirmed(recorded.modIdConfidence),
    isObsolete: asked.check.isObsolete,
    comparedAgainst: takenAt,
    newerFiles: passedOver,
    dismissed: passedOver.isNotEmpty,
  );
  final folded = foldDownloads([
    for (final own in before.layers)
      identical(own, asked) ? DownloadCheck(download: recorded, key: layer, check: settled) : own,
  ]);
  return folded.hasUpdate ? null : folded;
}

/// Marks a verdict the user has already waved away.
///
/// Applied **after** the verdict is computed rather than as an early return,
/// deliberately: the dialog goes on showing what is published, and the moment
/// the author releases something later than the dismissal the badge comes back
/// on its own. A dismissal that short-circuited the comparison would have to be
/// cleared by hand, which is the behaviour "not now" is supposed to avoid.
UpdateCheck _withDismissal(ModDownload download, UpdateCheck check) {
  final until = download.updatesDismissedUntil;
  if (until == null || !check.hasUpdate) return check;
  final reporting = check.dismissableUpTo;
  // No date on the finding at all: a dismissal cannot be shown to cover it, so
  // it does not. Erring toward still flagging is the safe direction.
  if (reporting == null || reporting.isAfter(until)) return check;
  return check.asDismissed(true);
}

/// The published record of the installed file, and how we found it.
class _Installed {
  const _Installed(this.file, this.evidence);
  final GbFile? file;
  final InstalledFileEvidence evidence;
}

/// A recorded `file_id` first, then a banked archive hash.
///
/// The hash is used **read-only** here. A match is exact-grade knowledge and it
/// costs nothing to apply — it is the same lookup the resolve dialog runs — but
/// *recording* it is a resolution, and resolutions are written by the dialog
/// and by the bulk pass, never as a side effect of asking a question.
_Installed _findInstalledFile(ModDownload download, List<GbFile> all) {
  if (download.fileId case final id?) {
    for (final file in all) {
      if (file.idRow == id) {
        return _Installed(file, InstalledFileEvidence.recorded);
      }
    }
    // Recorded, and no longer published in either list. Not "not found" — that
    // absence is itself the answer, and the caller reads `download.fileId` to
    // tell this apart from having nothing recorded at all.
    return const _Installed(null, InstalledFileEvidence.recorded);
  }

  final banked = InstalledModsIndex.normalizeArchiveMd5(download.archiveMd5);
  if (banked == null) return const _Installed(null, InstalledFileEvidence.none);
  for (final file in all) {
    if (InstalledModsIndex.normalizeArchiveMd5(file.md5Checksum) == banked) {
      return _Installed(file, InstalledFileEvidence.archiveHash);
    }
  }
  return const _Installed(null, InstalledFileEvidence.none);
}

/// The path taken when we know which file is installed.
///
/// Three questions in order, and the order is the design:
///
/// 1. **Is that file still offered?** If it has moved to the archived list — or
///    vanished from the page entirely — it has been superseded, and that is a
///    fact rather than a comparison. No version string is involved.
/// 2. **Is there a newer file wearing the same variant label?** `Main file`
///    v7.6 → `Main file` v7.7 is the shape an update actually takes on
///    GameBanana, and the label is what survives across releases. Both labels
///    must be non-empty: two unlabelled files matching each other is not
///    evidence of anything, it is two nulls.
/// 3. **Is there anything newer at all?** Then say only that. `v3.4` beside an
///    installed `v3.0` and `Glow demo` beside an installed `Main file` are
///    indistinguishable from here, and one of them is an update while the other
///    is not.
///
/// [releases] is applied **before** any of them: a file the author released
/// together with the installed one is a sibling variant and cannot be an
/// update of it, whatever its date or label says. That is the author's own
/// grouping rather than a guess, so it filters the candidate pool outright
/// instead of merely ranking it — which is why it can turn a flag off where
/// nothing else in this file can. Whether two files of one post count as
/// released together depends on whether the installed file is still offered
/// ([ReleaseGroups]), so that is worked out first.
UpdateCheck _judgeAgainstFile({
  required ModDownload download,
  required GbMod remote,
  required List<GbFile> current,
  required List<GbFile> candidates,
  required _Installed installed,
  required bool identityConfirmed,
  required ReleaseGroups releases,
}) {
  final file = installed.file;
  final hashMatched = installed.evidence == InstalledFileEvidence.archiveHash;
  // A checksum match is exact on its own, whatever tier the block records.
  final versionConfirmed =
      hashMatched || _isConfirmed(download.versionConfidence);
  final isGuess = !identityConfirmed || !versionConfirmed;

  // The label the block stored at install time is preferred over the published
  // record's, and that is load-bearing rather than tidy: `Mod/Multi` is the
  // bulk path and the *file* it names may since have been deleted outright, in
  // which case there is no published record to read a label from at all.
  final label =
      _labelKey(download.versionLabel) ?? _labelKey(file?.description);

  UpdateCheck result({
    required UpdateOutcome outcome,
    GbFile? candidate,
    List<GbFile> options = const <GbFile>[],
    bool matchesVariant = false,
    DateTime? newestListed,
  }) =>
      UpdateCheck(
        // The cap the locked decision asks for: with a guessed identity or a
        // guessed file, the strongest available claim is "possibly".
        outcome: isGuess && outcome == UpdateOutcome.updateAvailable
            ? UpdateOutcome.possiblyOutdated
            : outcome,
        installedFile: file,
        candidate: candidate,
        newerFiles: _newestFirst(options),
        candidateMatchesVariant: matchesVariant,
        evidence: installed.evidence,
        isGuess: isGuess,
        isObsolete: remote.isObsolete,
        comparedAgainst: file?.dateAdded,
        newestListed: newestListed,
      );

  // Everything the author did *not* ship alongside the installed file. With no
  // recorded file id there is nothing to be a sibling of, so the pool is
  // untouched — which is also the state for every mod with no update feed.
  // [candidates] is [current] without the files another layer holds, and
  // without an addon's own file when this is another file of its page.
  final installedId = file?.idRow ?? download.fileId;
  final stillOffered = file != null && !file.isArchived;
  final offered = installedId == null || releases.isEmpty
      ? candidates
      : [
          for (final f in candidates)
            if (!releases.sameRelease(installedId, f.idRow,
                installedOffered: stillOffered))
              f,
        ];

  if (!stillOffered) {
    // A file published before the installed one is no replacement for it. With only such files left, every one is listed.
    final since = file?.dateAdded ?? download.fileUploadedAt;
    final notOlder = [
      for (final f in offered)
        if (since == null || !(f.dateAdded?.isBefore(since) ?? false)) f,
    ];
    final options = notOlder.isEmpty ? offered : notOlder;
    final byLabel = _newestWithLabel(options, label);
    return result(
      outcome: UpdateOutcome.updateAvailable,
      // The successor by label, or — when the mod now publishes exactly one
      // file — that one, because there is nothing to choose between.
      candidate: byLabel ?? (options.length == 1 ? options.single : null),
      matchesVariant: byLabel != null,
      // Every one of them, because the installed one is gone and *any* of them
      // could be its replacement. This is the case where naming one file is
      // least defensible and showing the list matters most.
      options: options,
      // With nothing left to replace it, no newer file dates the finding.
      newestListed: offered.isEmpty ? _newest(current)?.dateAdded : null,
    );
  }

  final installedAt = file.dateAdded;
  if (installedAt == null) {
    // Nothing to compare against. Rare, and reported as up to date rather than
    // indeterminate: the file we installed is still the one being offered.
    return result(outcome: UpdateOutcome.upToDate);
  }

  // **Same declared version = same release, different variant.** The one use
  // the free-form `_sVersion` reliably supports: comparing two of them for an
  // *ordering* is hopeless, but comparing them for *equality* is not, and an
  // author who stamps two still-offered files `1.01` has said they are the same
  // version. Measured: a `FULL MOD` install with an `NSFW MOD` published nine
  // days later in its own update post, both `1.01` — no release group could
  // catch that one, and no label rule should.
  //
  // Scoped to this branch on purpose, and note this is where it differs from
  // the release groups above: two files stamped alike says something about
  // *those two files*, and against an archived install it would be arguing with
  // the archive flag. A release group survives onto that branch because it says
  // something different — a sibling published with your file is the old build
  // of the other variant, so it cannot be your replacement whatever happened to
  // yours since. There it holds only for the files the post went up with.
  final mine = _versionKey(file.version);
  final newer = [
    for (final f in offered)
      if (f.idRow != file.idRow &&
          (f.dateAdded?.isAfter(installedAt) ?? false) &&
          !(mine != null && _versionKey(f.version) == mine))
        f,
  ];
  if (newer.isEmpty) return result(outcome: UpdateOutcome.upToDate);

  final sameVariant = _newestWithLabel(newer, label);
  if (sameVariant != null) {
    return result(
      outcome: UpdateOutcome.updateAvailable,
      candidate: sameVariant,
      matchesVariant: true,
      options: newer,
    );
  }
  return result(
    outcome: UpdateOutcome.possiblyOutdated,
    candidate: _newest(newer),
    options: newer,
  );
}

/// The path taken for `assumed_latest` — "I don't know which file, I got it
/// around then."
///
/// **This is where the baseline clamp lives**, and this is the correct home for
/// it: the clamp is a fact about the mod page, not about the sidecar. The
/// per-mod resolve dialog clamps as it writes because it has the page in hand;
/// the zero-network bulk action cannot, by design. So stored baselines are a
/// mix of clamped and unclamped and the comparison must not assume otherwise —
/// an install date proxied from file timestamps can read *years* early for a
/// hand-copied library, leaving a baseline from before the mod existed.
///
/// It is a **sanity floor, not a false-positive filter**: every file a mod
/// publishes is at or after the mod's own creation date, so clamping there
/// excludes only whatever was uploaded at creation.
///
/// The verdict is capped at [UpdateOutcome.possiblyOutdated] structurally —
/// nothing here knows what is installed, only when it arrived.
///
/// [current] is already without the files another layer holds.
UpdateCheck _judgeAgainstBaseline({
  required ModDownload download,
  required GbMod remote,
  required List<GbFile> current,
}) {
  final baseline = OriginResolution.datedBaseline(download.baselineRemoteDate!, remote.dateAdded)!;

  final newer = [
    for (final f in current)
      if (f.dateAdded?.isAfter(baseline) ?? false) f,
  ];

  UpdateCheck result(
    UpdateOutcome outcome, {
    GbFile? candidate,
    List<GbFile> options = const <GbFile>[],
  }) =>
      UpdateCheck(
        outcome: outcome,
        candidate: candidate,
        newerFiles: _newestFirst(options),
        isGuess: true,
        isObsolete: remote.isObsolete,
        comparedAgainst: baseline,
      );

  if (newer.isNotEmpty) {
    // Every file published since the baseline, and on this path they are all
    // equally plausible: nothing here knows which file is installed, so the
    // "candidate" is only the newest, and the list is the honest answer.
    return result(
      UpdateOutcome.possiblyOutdated,
      candidate: _newest(newer),
      options: newer,
    );
  }
  // `_tsDateUpdated` is not read: it moves with every update post, and one after the baseline with no newer file has
  // nothing to install (`docs/update-checks.md` §3).
  return result(UpdateOutcome.upToDate);
}

/// `exact` or `user`. Everything else is a guess we recorded and label as one.
///
/// Delegates to the enum rather than restating the test: the bulk resolution
/// pass asks the same question to decide which identities still want a human's
/// confirmation, and two copies of "which tiers count as established" is a
/// disagreement waiting to happen.
bool _isConfirmed(OriginConfidence confidence) => confidence.isConfirmed;

/// Newest upload first, undated entries last, ties broken by id so the order is
/// stable across runs — a list the user reads must not reshuffle itself.
List<GbFile> _newestFirst(List<GbFile> files) => [...files]..sort((a, b) {
      final aDate = a.dateAdded;
      final bDate = b.dateAdded;
      if (aDate == null && bDate == null) return a.idRow.compareTo(b.idRow);
      if (aDate == null) return 1;
      if (bDate == null) return -1;
      final byDate = bDate.compareTo(aDate);
      return byDate != 0 ? byDate : a.idRow.compareTo(b.idRow);
    });

GbFile? _newest(List<GbFile> files) {
  GbFile? best;
  for (final file in files) {
    final date = file.dateAdded;
    if (date == null) continue;
    if (best == null || date.isAfter(best.dateAdded!)) best = file;
  }
  return best ?? (files.isEmpty ? null : files.first);
}

GbFile? _newestWithLabel(List<GbFile> files, String? label) {
  if (label == null) return null;
  return _newest([
    for (final file in files)
      if (_labelKey(file.description) == label) file,
  ]);
}

/// A declared version, normalised, or null when the author declared none.
///
/// Null-for-absent is the rule here as much as for labels: two files that both
/// omit `_sVersion` have not declared the same version, they have declared
/// nothing, and treating that as agreement would silence every unversioned mod
/// on the site.
String? _versionKey(String? value) {
  final key = value?.trim().toLowerCase();
  return key == null || key.isEmpty ? null : key;
}

/// Case- and whitespace-insensitive, and **null for an empty label**.
///
/// The nullness is the rule, not a guard: two files that both carry no variant
/// label are not thereby the same variant, and treating them as one would turn
/// "the author published something" into "the author replaced your file".
String? _labelKey(String? value) {
  if (value == null) return null;
  final key = value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
  return key.isEmpty ? null : key;
}

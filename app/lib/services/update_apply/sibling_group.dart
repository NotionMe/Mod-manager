/// **The other mods that came out of this archive**, and which folder of it is which.
///
/// One archive does not map to one mod: the import dialog offers "install separately", and each top-level folder becomes its own mod folder with its own origin block.
/// Updating them one at a time re-downloads the same file per member, and archives reach 1.24 GB ([`gamebanana-api.md`](../../../../docs/gamebanana-api.md) §8) —
/// so one download feeding every member is the whole point of this.
///
/// ## Two identifiers, and neither of them is a folder name
///
/// **Which mods came from one archive** is `ingest.sibling_group`, an id stamped on every folder one import produced. Never `mod_id` + `file_id`:
/// two mods from the same *page*, installed separately at different times, carry the same pair, and the offline backfill produces exactly that by accident —
/// common and expected, observed twice in a 23-mod library ([`origin-tracking.md`](../../../../docs/origin-tracking.md) §3).
/// Reading a shared id as a group would write one mod's archive over another's folder.
///
/// **Which folder of the archive belongs to which mod** is `ingest.folders`, the archive-relative basename.
/// That is why it is recorded rather than derived from the mod's own folder name: the user renames their folders, and the sidecar survives it.
///
/// ## Why a record may drive a write where a guess may not
///
/// Everything else this app infers about a folder may inform and never drive. The difference is that a sibling group is not an inference:
/// the app watched one archive become these folders and wrote it down, which is the same grounds on which the write it is about to do is `exact`.
///
/// **Consequence:** a backfilled library has no groups and never will — nothing on disk records that two folders came from one archive —
/// so this only ever fires for an archive installed through the app.
///
/// Pure: no filesystem, no dialogs, no network. It composes [updateWriteRoute] and [planUpdateLayout], which are pure for the same reason.
library;

import '../../models/character_info.dart';
import '../../models/gamebanana/gb_file.dart';
import '../../models/mod_download.dart';
import '../../models/mod_ingest.dart';
import 'update_layout.dart';
import 'update_write_route.dart';

/// Why a member of the group is not offered.
enum SiblingRefusal {
  /// Its stack does not put this download at the bottom, so this write would not be that folder's base — or it does not record this download at all.
  notBase,

  /// It already holds the file this would install. Offline and exact: the recorded file id, never a check.
  alreadyCurrent,

  /// Its recorded folder is not in this archive under any name, and there is more than one folder to pick from.
  layoutChanged,

  /// Two members claim the same folder of the archive, so which is which cannot be known.
  sourceCollision,
}

/// One mod the archive can be written into, and how.
class SiblingTarget {
  const SiblingTarget({
    required this.mod,
    required this.route,
    required this.source,
  });

  final ModInfo mod;

  /// How this folder takes the write — always [UpdateWriteKind.base] here.
  final UpdateWriteRoute route;

  /// The top-level folder of the archive this member's files come from, as a basename.
  final String source;
}

/// A member that is not offered, and the reason to say out loud.
class SiblingRefused {
  const SiblingRefused({required this.mod, required this.reason});

  final ModInfo mod;
  final SiblingRefusal reason;
}

class SiblingGroupPlan {
  const SiblingGroupPlan({
    this.targets = const <SiblingTarget>[],
    this.refused = const <SiblingRefused>[],
    this.primaryRefused,
  });

  static const SiblingGroupPlan none = SiblingGroupPlan();

  /// The **other** members this archive can be written into. Never the mod the user pressed Update on — the caller already has that one and prepends it.
  final List<SiblingTarget> targets;

  final List<SiblingRefused> refused;

  /// Set when the **primary** collides with a sibling over one folder, which is the one refusal that can reach the mod the user chose.
  final SiblingRefusal? primaryRefused;

  bool get isEmpty =>
      targets.isEmpty && refused.isEmpty && primaryRefused == null;
}

/// The other mods of [primary]'s archive, split into what can be written and what cannot.
///
/// [subjectModId] is the download being updated and [target] the file that would be installed. [incomingFolders] are the archive's top-level folder **basenames**.
SiblingGroupPlan planSiblingUpdates({
  required ModInfo primary,
  required Iterable<ModInfo> library,
  required int subjectModId,
  required GbFile target,
  required List<String> incomingFolders,

  /// The layout the primary is written with when it is not its recorded one: the answer the user gave at a layout stop.
  /// Without it the primary's claims are read off a record that just failed to replay, so it claims nothing.
  ModIngest? primaryIngest,
}) {
  final screened = _screenMembers(
    primary: primary,
    library: library,
    subjectModId: subjectModId,
    target: target,
  );
  if (screened.kept.isEmpty && screened.refused.isEmpty) {
    return SiblingGroupPlan.none;
  }

  final targets = <SiblingTarget>[];
  final refused = [...screened.refused];

  for (final candidate in screened.kept) {
    final member = candidate.mod;
    final route = candidate.route;

    final layout = planUpdateLayout(
      ingest: member.origin?.ingest,
      incomingFolders: incomingFolders,
    );
    // `separate` is the only mode a group is ever written for — `combined` is precisely the case where one archive produced one mod — so a proceeding layout here is always a single mapping.
    if (!layout.canProceed || layout.mappings.length != 1) {
      refused.add(
        SiblingRefused(mod: member, reason: SiblingRefusal.layoutChanged),
      );
      continue;
    }

    targets.add(SiblingTarget(
      mod: member,
      route: route,
      source: layout.mappings.single.source,
    ));
  }

  final primarySources = _sourcesFor(
    primaryIngest ?? primary.origin?.ingest,
    incomingFolders,
  );

  // **The collision guard**, and the one thing grouping can see that a per-mod update structurally cannot: on its own each member matches its recorded folder, writes, and is silently wrong.
  // Two recorded names differing only in case reach it, against a repack that kept one of them.
  //
  // Every claimant is refused, the primary included.
  // Guessing which of two mods a folder became is the thing `layoutChanged` already refuses to do, and being the mod the user pressed the button on is not evidence.
  //
  // It also catches the commoner shape: [planUpdateLayout] absorbs a renamed upstream folder when there is **only one** to pick, which is right for a lone mod and wrong for a group —
  // every member absorbs the same folder. An archive that collapsed several folders into one is therefore refused rather than written into every member.
  // The absorption is not lost: a group whose other members are deleted has nothing left to contest it, and the primary takes the ordinary single-mod path.
  final claims = <String, int>{};
  for (final source in [
    ...primarySources,
    for (final target in targets) target.source,
  ]) {
    final key = source.toLowerCase();
    claims[key] = (claims[key] ?? 0) + 1;
  }
  bool contested(String source) => (claims[source.toLowerCase()] ?? 0) > 1;

  final kept = <SiblingTarget>[];
  for (final target in targets) {
    if (contested(target.source)) {
      refused.add(
        SiblingRefused(mod: target.mod, reason: SiblingRefusal.sourceCollision),
      );
      continue;
    }
    kept.add(target);
  }

  return SiblingGroupPlan(
    targets: kept,
    refused: refused,
    primaryRefused: primarySources.any(contested) ? SiblingRefusal.sourceCollision : null,
  );
}

/// The archive's other mods that this file would actually change.
///
/// **What can be answered before the download**, and the reason this is separate from [planSiblingUpdates]:
/// membership and the recorded file id are on record, where which folder each member takes needs the archive in hand.
/// So the update dialog can say "2 other mods came from this archive" without promising anything about them.
List<ModInfo> siblingsAwaiting({
  required ModInfo primary,
  required Iterable<ModInfo> library,
  required int subjectModId,
  required GbFile target,
}) =>
    [
      for (final candidate in _screenMembers(
        primary: primary,
        library: library,
        subjectModId: subjectModId,
        target: target,
      ).kept)
        candidate.mod,
    ];

/// One member of the group that this write could reach, with how it would land.
class _Candidate {
  const _Candidate(this.mod, this.route);

  final ModInfo mod;
  final UpdateWriteRoute route;
}

/// Membership, and the two refusals that need no archive.
///
/// Shared so the pre-download count and the preview cannot come to disagree about who is in the group.
({List<_Candidate> kept, List<SiblingRefused> refused}) _screenMembers({
  required ModInfo primary,
  required Iterable<ModInfo> library,
  required int subjectModId,
  required GbFile target,
}) {
  final group = primary.origin?.ingest?.siblingGroup;
  // The fast exit, and it is the case for essentially every mod in a real library. Answered from data already in hand, so nothing is scanned.
  if (group == null) {
    return (kept: const <_Candidate>[], refused: const <SiblingRefused>[]);
  }

  final kept = <_Candidate>[];
  final refused = <SiblingRefused>[];

  for (final member in library) {
    if (member.id == primary.id) continue;
    if (member.origin?.ingest?.siblingGroup != group) continue;

    // A member is written only as its own base, so the base of that page is the layer asked for.
    final route = updateWriteRoute(
      origin: member.origin,
      subject: DownloadKey.base(subjectModId),
    );
    if (route.kind != UpdateWriteKind.base) {
      refused.add(SiblingRefused(mod: member, reason: SiblingRefusal.notBase));
      continue;
    }

    // Unknown is not a match: a folder with no recorded file id is a target, not something already holding this version.
    if (member.origin?.base?.fileId == target.idRow) {
      refused.add(
        SiblingRefused(mod: member, reason: SiblingRefusal.alreadyCurrent),
      );
      continue;
    }

    kept.add(_Candidate(member, route));
  }

  return (kept: kept, refused: refused);
}

/// Which folders of the archive the primary takes: one for a separate layout, several for a combined one,
/// and none when [ingest] cannot be replayed, in which case it claims nothing and cannot be contested.
List<String> _sourcesFor(ModIngest? ingest, List<String> incomingFolders) {
  final layout = planUpdateLayout(
    ingest: ingest,
    incomingFolders: incomingFolders,
  );
  if (!layout.canProceed) return const <String>[];
  return [for (final mapping in layout.mappings) mapping.source];
}

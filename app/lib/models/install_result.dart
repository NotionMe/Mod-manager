import 'app_notification.dart';

/// The outcome of installing an archive into the mod library.
///
/// More than success and failure, because "no new mod" is not automatically a
/// failure: the user may have cancelled the folder-selection dialog, every
/// folder in the archive may already exist, the archive may hold no mod folder
/// at all, or it may be a patch that went into a mod the library had. Those
/// deserve different words — silence, a note, a warning and the patch's own
/// line — and only a failure is an error.
///
/// Lives here rather than inside a screen because both ingest entry points
/// produce one and both need to render it identically.
class InstallResult {
  const InstallResult._({
    required this.mods,
    this.warnings = const [],
    this.failure,
    this.failureKind,
    this.characterId,
    this.filed,
    this.failureSaid = false,
    this.patched = const [],
  });

  /// Names of the mods that were created.
  final List<String> mods;

  /// What the user has to **act on** — a mod with no `.ini`, a download that
  /// turned out to be a patch, a sidecar that could not be written.
  ///
  /// A list rather than one joined string: each of these needs a different
  /// thing doing about it, so each is raised as its own warning beside the
  /// success. Joining them with newlines made one notification that had to be
  /// read to the end to find out how many problems it described.
  ///
  /// Deliberately not a description of what the install did. It used to carry
  /// the auto-tags and the list of metadata fields copied off the mod page, and
  /// that is the app narrating its own bookkeeping at the one moment the user
  /// wants a single fact: the mod arrived.
  final List<NotificationLines> warnings;

  /// The message for an outcome that made no new mod, with [failureKind]
  /// saying whether that is a problem, merely a note, or a patch that went in.
  final NotificationLines? failure;
  final NotificationKind? failureKind;

  /// The [failure]'s own card was already raised by the step that failed, so reporting the result raises none.
  final bool failureSaid;

  /// The mods the library already had that a patch of this download went into, for an install that made no new mod.
  final List<String> patched;

  /// The character every folder in this archive was filed under, when the
  /// install knew it. One archive comes from one mod page, so a result naming
  /// five folders still has one character.
  final String? characterId;

  /// What a Browse install filed its first new mod under, Unassigned included: what its job records.
  final ({String? character, String? member})? filed;

  factory InstallResult.success(
    List<String> mods, {
    List<NotificationLines> warnings = const [],
    String? characterId,
    ({String? character, String? member})? filed,
  }) =>
      InstallResult._(
        mods: mods,
        warnings: warnings,
        characterId: characterId,
        filed: filed,
      );

  /// No new mod, since every patch was for a mod the library already had. The first of [lines] is the result, and the
  /// others go beside it. [patched] names the mods a patch went into, none when all of them failed, and [characterId]
  /// is the first one's.
  factory InstallResult.patchesOnly(
    List<NotificationLines> lines, {
    required List<String> patched,
    String? characterId,
  }) =>
      InstallResult._(
        mods: const [],
        warnings: lines.sublist(1),
        failure: lines.first,
        failureKind: lines.first.kind,
        patched: patched,
        characterId: characterId,
      );

  /// Nothing installed, and nothing went wrong: every folder already exists.
  factory InstallResult.note(String title, String body) => InstallResult._(
        mods: const [],
        failure: NotificationLines(title, body, kind: NotificationKind.note),
        failureKind: NotificationKind.note,
      );

  /// Nothing installed, though nothing failed either: the archive held no mod folder.
  factory InstallResult.warning(String title, String body) => InstallResult._(
        mods: const [],
        failure: NotificationLines(title, body),
        failureKind: NotificationKind.warning,
      );

  /// [actions] are the error card's buttons, such as Open folder where the archive was kept.
  factory InstallResult.error(String title, String body, {List<NotificationAction> actions = const []}) =>
      InstallResult._(
        mods: const [],
        failure: NotificationLines(title, body, kind: NotificationKind.error, actions: actions),
        failureKind: NotificationKind.error,
      );

  /// Nothing installed because a step failed that raised its own card, titled [title]: the job ends failed with that
  /// title, and no second card says the same.
  factory InstallResult.failedAsSaid(String title) => InstallResult._(
        mods: const [],
        failure: NotificationLines(title, '', kind: NotificationKind.error),
        failureKind: NotificationKind.error,
        failureSaid: true,
      );

  /// No-op result (e.g. the user cancelled the folder-selection dialog):
  /// [when] renders nothing.
  factory InstallResult.cancelled() => const InstallResult._(mods: []);

  void when({
    required void Function(
      List<String> mods,
      List<NotificationLines> warnings,
      String? characterId,
    ) success,
    required void Function(NotificationLines lines) failed,
  }) {
    if (failure case final lines?) {
      failed(lines);
      return;
    }

    if (mods.isNotEmpty) {
      success(mods, warnings, characterId);
    }
  }
}

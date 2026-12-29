import '../services/log/logger.dart';
import 'gamebanana/gb_file.dart';
import 'installed_file.dart';
import 'origin_enums.dart';

/// One tag rather than a logger per model: a role that disagrees with its
/// position is a fact about a **file**, and a reader chasing it wants every such
/// line together.
final Logger _log = Logger('sidecar');

/// Where a download sits in the folder's stack.
///
/// **Position is the truth and this tag is a check on it.** The list is ordered
/// bottom-up, so index 0 is [base] and everything above it is a [patch]; the tag
/// is written from the position every time. On read, a tag that disagrees with
/// its index **loses** — and says so in the log, which is the whole reason it is
/// stored. A sidecar is a file users can open and share, so a hand edit that
/// reorders the list would otherwise change what every entry means in silence.
///
/// It is also what makes the file legible. `"role": "patch"` on the second entry
/// tells a reader what the ordering means without them having to know the rule.
enum DownloadRole {
  /// The bottom of the stack — what everything above it is written over.
  ///
  /// **Not the same as "is a whole mod".** For a folder the app recognised as
  /// patch-shaped and whose real base nobody has named, the patch is the bottom
  /// of the stack that exists and carries this role; `ingest.patch_shaped` is
  /// the separate fact that the folder's own ingest was a patch. Position
  /// cannot express that, so the flag does — and it survives being told what
  /// the patch applies to, because what was ingested does not change.
  base('base'),

  /// Written over what is below it, replacing some of those files and adding
  /// others.
  patch('patch');

  const DownloadRole(this.wire);

  final String wire;

  /// The role an entry at [index] must have.
  static DownloadRole forIndex(int index) =>
      index == 0 ? DownloadRole.base : DownloadRole.patch;

  /// Null for anything unrecognised, so a disagreement is distinguishable from
  /// a value this build has never heard of. Both lose to the index either way.
  static DownloadRole? parse(Object? raw) {
    if (raw is! String) return null;
    for (final role in DownloadRole.values) {
      if (role.wire == raw) return role;
    }
    return null;
  }
}

/// **Which layer of a folder**: its mod page and its place.
///
/// A page can be the base and a patch at once (a lone `.ini` fix on the base's
/// own page), so the pair names a layer where a mod id alone would reach both.
/// A page can also be two patches, and then the key names both: an update by
/// the key is refused, an Ignore writes both, and a write that adds or takes out
/// a layer names it by its `uid` instead. An update
/// leaves a layer where it is, so the key survives a newer file; it changes only
/// when a base is named under a patch or the bottom layer is removed.
class DownloadKey {
  const DownloadKey(this.modId, this.role);

  const DownloadKey.base(this.modId) : role = DownloadRole.base;

  const DownloadKey.patch(this.modId) : role = DownloadRole.patch;

  final int modId;
  final DownloadRole role;

  @override
  bool operator ==(Object other) =>
      other is DownloadKey && other.modId == modId && other.role == role;

  @override
  int get hashCode => Object.hash(modId, role);

  @override
  String toString() => 'DownloadKey(${role.wire} #$modId)';
}

/// **One download in a mod folder**: which remote file it is, how sure we are,
/// and which files it laid down.
///
/// A mod folder is a **stack of downloads** — written bottom-up, each laying
/// files down and overwriting what the ones below it put there. That is the
/// whole physical truth of a mixed folder, and this is one layer of it.
///
/// Every layer carries the same fields. There is no reduced type for "the other
/// ones", because there is no privileged one: which download a person happened
/// to install first is not a fact about the folder, and a model that recorded it
/// as one made the same pair of mods read differently for two users who did the
/// same thing in a different order.
///
/// What stays **outside** this list, on [ModOrigin] itself, is what a folder has
/// exactly one of: the service, how it got here, when it was installed, the
/// archive layout to replay, and whether the user wants it watched at all. A
/// per-layer mute would be a second switch on one card, and the installed-mods
/// index depends on there being exactly one.
class ModDownload {
  const ModDownload({
    this.role = DownloadRole.base,
    this.uid,
    this.modId,
    this.modIdConfidence = OriginConfidence.unknown,
    this.name,
    this.fileId,
    this.version,
    this.versionLabel,
    this.fileName,
    this.fileUploadedAt,
    this.versionConfidence = OriginConfidence.unknown,
    this.archiveMd5,
    this.baselineRemoteDate,
    this.updatesDismissedUntil,
    this.files = const <InstalledFile>[],
  });

  /// Redundant with this entry's index — see [DownloadRole].
  final DownloadRole role;

  /// **What names this layer within its folder**, page or no page.
  ///
  /// [modId] cannot: a patch dragged in from disk has none, and one page can be the base and a patch at once.
  /// Opaque lowercase hex from `newLayerUid`, unique in the stack. It stays with the layer through a reorder, an update
  /// of that layer and a rebind. The ingest and the stack operations give one to every layer they add, so it is null
  /// only for a layer built and not yet put in a stack, or one read without a usable value (a record that predates
  /// layer uids, a hand edit, a repeat), which the scan names.
  final String? uid;

  /// The remote mod id, or null when nobody knows which mod this is.
  ///
  /// **Nullable on every layer, including a patch.** A patch the app wrote into
  /// a folder from a local archive has no page — but the install still knows
  /// exactly which files it laid down, so the layer is worth recording: it gets
  /// set aside when the base updates and it can be taken back out. What it
  /// cannot do is be checked for updates, and that follows from the null rather
  /// than needing to be said anywhere else.
  final int? modId;

  final OriginConfidence modIdConfidence;

  /// The mod page's title as the app last saw it, for display only.
  ///
  /// **A copy of the remote's name, never an answer to which mod this is**:
  /// [modId] is that. Written by whatever fetches the page (an install, an
  /// update check, the tracking dialog) and rewritten whenever a fetch finds it
  /// changed, so a folder lists its downloads by name after a restart without a
  /// request. Null until a page has been seen, and cleared by a rebind to
  /// another mod, whose name it is not.
  final String? name;

  /// Which *file* of that mod this is. A mod publishes many.
  final int? fileId;

  final String? version;

  /// The author's free-text variant marker ("white hair ver"). **Never
  /// conflated with [version]** — that makes two variants of one release look
  /// like two releases.
  final String? versionLabel;

  /// The filename GameBanana listed for [fileId] when the app downloaded it, for display only.
  ///
  /// Kept so "You have" can still name the file once the author deletes it from the page, where nothing else is left
  /// to read a name from. Written with [fileId] by every write that records a file off a page ([withFile]), and
  /// cleared wherever [fileId] is.
  final String? fileName;

  /// The upload date GameBanana listed for [fileId], kept beside [fileName] for the same reason.
  final DateTime? fileUploadedAt;

  final OriginConfidence versionConfidence;

  /// md5 of the archive this layer came from. A **matching key, never an
  /// integrity claim**. Null for bytes the app did not fetch.
  final String? archiveMd5;

  /// For [OriginConfidence.assumedLatest]: only flag remote files newer than
  /// this. Per layer, because the two downloads arrived at different times.
  final DateTime? baselineRemoteDate;

  /// "I have seen what this mod published up to here and I don't want it."
  ///
  /// Per layer, and that is the point: waving away the patch's release must not
  /// silence the mod it patches.
  final DateTime? updatesDismissedUntil;

  /// **Which files in the folder this layer put there**, sized and marked by
  /// whether each went over something — see [InstalledFile].
  ///
  /// What makes the stack actionable rather than merely descriptive: it is how a
  /// layer is set aside for an update to the one below it, and how it is taken
  /// back out. Empty means **unknown**, never "this layer wrote nothing" —
  /// everything installed before the record existed has none, and it cannot be
  /// reconstructed, since a folder assembled from two downloads looks exactly
  /// like one that came from a single archive.
  final List<InstalledFile> files;

  /// Whether this layer can be asked about at all.
  bool get hasIdentity => modId != null;

  /// The name of this layer in its folder, or null for one with no page.
  DownloadKey? get key => switch (modId) {
        final id? => DownloadKey(id, role),
        null => null,
      };

  /// Whether the app knows which of the folder's files are this layer's.
  bool get hasFileRecord => files.isNotEmpty;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'role': role.wire,
        if (uid != null) 'uid': uid,
        if (modId != null) 'mod_id': modId,
        if (modIdConfidence != OriginConfidence.unknown)
          'mod_id_confidence': modIdConfidence.wire,
        if (name != null) 'name': name,
        if (fileId != null) 'file_id': fileId,
        if (version != null) 'version': version,
        if (versionLabel != null) 'version_label': versionLabel,
        if (fileName != null) 'file_name': fileName,
        if (fileUploadedAt != null) 'file_uploaded_at': fileUploadedAt!.toUtc().toIso8601String(),
        if (versionConfidence != OriginConfidence.unknown)
          'version_confidence': versionConfidence.wire,
        if (archiveMd5 != null) 'archive_md5': archiveMd5,
        if (baselineRemoteDate != null)
          'baseline_remote_date': baselineRemoteDate!.toUtc().toIso8601String(),
        if (updatesDismissedUntil != null)
          'updates_dismissed_until':
              updatesDismissedUntil!.toUtc().toIso8601String(),
        if (files.isNotEmpty)
          'files': [for (final file in files) file.toJson()],
      };

  /// Parses one layer at [index], whose role it takes from that index.
  ///
  /// **Never throws, and returns null only for something that is not an object
  /// at all.** Unlike the old companion type there is no identity requirement:
  /// a layer with no mod id is a download nobody can name, which is a thing that
  /// happens and is worth recording. What makes an entry worthless is carrying
  /// neither an identity nor a file list, and that is checked by the caller,
  /// which is the only place that knows what the other entries hold.
  static ModDownload? fromJson(Object? raw, {required int index}) {
    if (raw is! Map) return null;
    final declared = DownloadRole.parse(raw['role']);
    final actual = DownloadRole.forIndex(index);
    if (declared != null && declared != actual) {
      _log.warning('a recorded download role disagrees with its position',
          fields: {
            'index': index,
            'declared': declared.wire,
            'position': actual.wire,
          });
    }
    return ModDownload(
      // The index wins, always. See [DownloadRole].
      role: actual,
      uid: _uid(raw['uid']),
      modId: _int(raw['mod_id']),
      modIdConfidence: OriginConfidence.parse(raw['mod_id_confidence']),
      name: _string(raw['name']),
      fileId: _int(raw['file_id']),
      version: _string(raw['version']),
      versionLabel: _string(raw['version_label']),
      fileName: _string(raw['file_name']),
      fileUploadedAt: _date(raw['file_uploaded_at']),
      versionConfidence: OriginConfidence.parse(raw['version_confidence']),
      archiveMd5: _string(raw['archive_md5']),
      baselineRemoteDate: _date(raw['baseline_remote_date']),
      updatesDismissedUntil: _date(raw['updates_dismissed_until']),
      files: InstalledFile.parseList(raw['files']),
    );
  }

  ModDownload copyWith({
    DownloadRole? role,
    String? uid,
    int? modId,
    OriginConfidence? modIdConfidence,
    String? name,
    int? fileId,
    String? version,
    String? versionLabel,
    String? fileName,
    DateTime? fileUploadedAt,
    OriginConfidence? versionConfidence,
    String? archiveMd5,
    DateTime? baselineRemoteDate,
    DateTime? updatesDismissedUntil,
    List<InstalledFile>? files,
  }) =>
      ModDownload(
        role: role ?? this.role,
        uid: uid ?? this.uid,
        modId: modId ?? this.modId,
        modIdConfidence: modIdConfidence ?? this.modIdConfidence,
        name: name ?? this.name,
        fileId: fileId ?? this.fileId,
        version: version ?? this.version,
        versionLabel: versionLabel ?? this.versionLabel,
        fileName: fileName ?? this.fileName,
        fileUploadedAt: fileUploadedAt ?? this.fileUploadedAt,
        versionConfidence: versionConfidence ?? this.versionConfidence,
        archiveMd5: archiveMd5 ?? this.archiveMd5,
        baselineRemoteDate: baselineRemoteDate ?? this.baselineRemoteDate,
        updatesDismissedUntil:
            updatesDismissedUntil ?? this.updatesDismissedUntil,
        files: files ?? this.files,
      );

  /// Points this layer at [modId], clearing whatever only described the mod it
  /// used to name.
  ///
  /// **The clearing is the rule and this is its one copy.** A file id, a
  /// version, a label and a baseline are meaningful only relative to one mod
  /// page; carried across a rebind they leave a record asserting that mod B
  /// ships file 555 of mod A. A dismissal is a statement about the old mod's
  /// releases.
  ///
  /// [archiveMd5] survives on purpose: the hash is a fact about the archive we
  /// extracted, not about which mod we currently believe it to be — which is
  /// exactly what lets a banked hash be matched against the **new** mod's
  /// published checksums.
  ///
  /// So do [files]: they name what is on disk, and disk did not change because
  /// somebody corrected a record.
  ///
  /// [name] is the new mod's, when the caller has its page; without one a
  /// rebind clears the old mod's name and keeps it otherwise.
  ModDownload boundTo({
    required int modId,
    required OriginConfidence confidence,
    String? name,
  }) {
    final rebinding = this.modId != null && this.modId != modId;
    return ModDownload(
      role: role,
      uid: uid,
      modId: modId,
      modIdConfidence: confidence,
      name: name ?? (rebinding ? null : this.name),
      fileId: rebinding ? null : fileId,
      version: rebinding ? null : version,
      versionLabel: rebinding ? null : versionLabel,
      fileName: rebinding ? null : fileName,
      fileUploadedAt: rebinding ? null : fileUploadedAt,
      versionConfidence:
          rebinding ? OriginConfidence.unknown : versionConfidence,
      archiveMd5: archiveMd5,
      baselineRemoteDate: rebinding ? null : baselineRemoteDate,
      updatesDismissedUntil: rebinding ? null : updatesDismissedUntil,
      files: files,
    );
  }

  /// This layer after the app downloaded and wrote a file over it.
  ///
  /// Longhand rather than [copyWith] because the interesting half is what gets
  /// **cleared**, which `copyWith` cannot express. Two fields go and each
  /// would otherwise be a lie about the folder as it now stands:
  ///
  /// - **`baselineRemoteDate`** — "I don't know which file, I got it around
  ///   then". We now know exactly which file, so a date comparison would be a
  ///   weaker answer sitting beside a stronger one.
  /// - **`updatesDismissedUntil`** — they waved an update away and have now
  ///   taken it. Stored as a date at or after this file's, keeping it silences
  ///   the *next* release too. Unless the caller hands in
  ///   [updatesDismissedUntil]: a pick below the newest file listed passes the
  ///   ones above it over, and `dismissalAfterTaking` says what that is worth.
  ///
  /// Both confidences reach `exact` on the same grounds a marketplace install
  /// does: the user picked this row of this mod's file list and we wrote exactly
  /// that file id.
  ModDownload updatedTo({
    required int modId,
    required GbFile file,
    String? archiveMd5,
    List<InstalledFile>? files,
    DateTime? updatesDismissedUntil,
  }) =>
      ModDownload(
        role: role,
        uid: uid,
        modId: modId,
        modIdConfidence: OriginConfidence.exact,
        // The old name only while it is still the same mod's.
        name: modId == this.modId ? name : null,
        archiveMd5: archiveMd5 ?? this.archiveMd5,
        updatesDismissedUntil: updatesDismissedUntil,
        // **Null keeps the old list.** A caller that cannot say what it wrote
        // knows less than the record does, and an empty list would claim this
        // layer put nothing in the folder.
        files: files ?? this.files,
      ).withFile(file, confidence: OriginConfidence.exact);

  /// This layer holding [file] of its page at [confidence]: its `file_id`, `version` (`_sVersion`), `version_label`
  /// (`_sDescription`), `file_name` and `file_uploaded_at`. This layer unchanged when [file] is null.
  ///
  /// The one place a page's file becomes a layer's record. A different file replaces all five, null included, so
  /// nothing of the file the layer held before is left describing the one it holds now. The file already on record
  /// keeps its recorded version and label where the page's row has none: the label is what the update check matches a
  /// successor by once the file is deleted, and an author blanking the row's text does not change what the file was.
  ModDownload withFile(GbFile? file, {required OriginConfidence confidence}) {
    if (file == null) return this;
    final same = file.idRow == fileId;
    return ModDownload(
      role: role,
      uid: uid,
      modId: modId,
      modIdConfidence: modIdConfidence,
      name: name,
      fileId: file.idRow,
      version: same ? file.version ?? version : file.version,
      versionLabel: same ? file.description ?? versionLabel : file.description,
      fileName: file.file,
      fileUploadedAt: file.dateAdded,
      versionConfidence: confidence,
      archiveMd5: archiveMd5,
      baselineRemoteDate: baselineRemoteDate,
      updatesDismissedUntil: updatesDismissedUntil,
      files: files,
    );
  }

  /// "I don't know which file":`assumed_latest` with [baseline], and no file, version, label or file name,
  /// which [copyWith] cannot clear. A file left on record would be the answer the update check reads,
  /// and the date would go unused.
  ModDownload withDateOnly(DateTime baseline) => ModDownload(
        role: role,
        uid: uid,
        modId: modId,
        modIdConfidence: modIdConfidence,
        name: name,
        versionConfidence: OriginConfidence.assumedLatest,
        archiveMd5: archiveMd5,
        baselineRemoteDate: baseline,
        updatesDismissedUntil: updatesDismissedUntil,
        files: files,
      );

  /// Sets [versionConfidence] and [baselineRemoteDate] to exactly these, null included, which [copyWith] cannot
  /// express.
  ModDownload withVersionBaseline(OriginConfidence confidence, DateTime? baseline) => ModDownload(
        role: role,
        uid: uid,
        modId: modId,
        modIdConfidence: modIdConfidence,
        name: name,
        fileId: fileId,
        version: version,
        versionLabel: versionLabel,
        fileName: fileName,
        fileUploadedAt: fileUploadedAt,
        versionConfidence: confidence,
        archiveMd5: archiveMd5,
        baselineRemoteDate: baseline,
        updatesDismissedUntil: updatesDismissedUntil,
        files: files,
      );

  /// Sets [fileName] and [fileUploadedAt] to exactly these, null included, which [copyWith] cannot express.
  ModDownload withFileFacts({required String? fileName, required DateTime? fileUploadedAt}) => ModDownload(
        role: role,
        uid: uid,
        modId: modId,
        modIdConfidence: modIdConfidence,
        name: name,
        fileId: fileId,
        version: version,
        versionLabel: versionLabel,
        fileName: fileName,
        fileUploadedAt: fileUploadedAt,
        versionConfidence: versionConfidence,
        archiveMd5: archiveMd5,
        baselineRemoteDate: baselineRemoteDate,
        updatesDismissedUntil: updatesDismissedUntil,
        files: files,
      );

  /// Clears [updatesDismissedUntil], which [copyWith] cannot express.
  ModDownload withUpdatesUndismissed() => ModDownload(
        role: role,
        uid: uid,
        modId: modId,
        modIdConfidence: modIdConfidence,
        name: name,
        fileId: fileId,
        version: version,
        versionLabel: versionLabel,
        fileName: fileName,
        fileUploadedAt: fileUploadedAt,
        versionConfidence: versionConfidence,
        archiveMd5: archiveMd5,
        baselineRemoteDate: baselineRemoteDate,
        files: files,
      );

  /// Sets [uid] to exactly [uid], null included, which [copyWith] cannot express.
  ModDownload withUid(String? uid) => ModDownload(
        role: role,
        uid: uid,
        modId: modId,
        modIdConfidence: modIdConfidence,
        name: name,
        fileId: fileId,
        version: version,
        versionLabel: versionLabel,
        fileName: fileName,
        fileUploadedAt: fileUploadedAt,
        versionConfidence: versionConfidence,
        archiveMd5: archiveMd5,
        baselineRemoteDate: baselineRemoteDate,
        updatesDismissedUntil: updatesDismissedUntil,
        files: files,
      );

  /// Value equality over **every** field.
  ///
  /// [ModOrigin] needs it for the mods screen's "did anything actually change?"
  /// guard, which compares the whole block to decide whether a rescan may push
  /// new state. A field left out here is a card that goes on showing its old
  /// verdict after a write that succeeded.
  @override
  bool operator ==(Object other) =>
      other is ModDownload &&
      other.role == role &&
      other.uid == uid &&
      other.modId == modId &&
      other.modIdConfidence == modIdConfidence &&
      other.name == name &&
      other.fileId == fileId &&
      other.version == version &&
      other.versionLabel == versionLabel &&
      other.fileName == fileName &&
      other.fileUploadedAt == fileUploadedAt &&
      other.versionConfidence == versionConfidence &&
      other.archiveMd5 == archiveMd5 &&
      other.baselineRemoteDate == baselineRemoteDate &&
      other.updatesDismissedUntil == updatesDismissedUntil &&
      _sameFiles(other.files, files);

  static bool _sameFiles(List<InstalledFile> a, List<InstalledFile> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        role,
        uid,
        modId,
        modIdConfidence,
        name,
        fileId,
        version,
        versionLabel,
        fileName,
        fileUploadedAt,
        versionConfidence,
        archiveMd5,
        baselineRemoteDate,
        updatesDismissedUntil,
        Object.hashAll(files),
      );

  @override
  String toString() =>
      'ModDownload(${role.wire}${modId == null ? '' : ' #$modId'})';

  static String? _string(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// A uid names a directory, so only the shape the app mints is read: anything else (a path, a hand edit) is none.
  static final RegExp _uidShape = RegExp(r'^[0-9a-f]{8,32}$');

  static String? _uid(Object? value) =>
      value is String && _uidShape.hasMatch(value) ? value : null;

  static int? _int(Object? value) {
    if (value is int) return value;
    // Tolerated rather than trusted: a hand-edited or foreign sidecar may hold
    // the string form, and refusing it loudly would cost the user their file.
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  static DateTime? _date(Object? value) =>
      value is String ? DateTime.tryParse(value)?.toUtc() : null;
}

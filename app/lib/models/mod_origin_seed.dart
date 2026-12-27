import 'gamebanana/gb_file.dart';
import 'installed_file.dart';
import 'mod_download.dart';
import 'origin_enums.dart';

/// What the caller knows about a mod at the moment it is ingested.
///
/// Separate from `ModOrigin` because the two are known at different points: a
/// seed is what the *UI* has when it hands folders to the importer, while the
/// finished origin block also needs facts only the importer learns — how many
/// mods the archive actually produced, which folders survived a duplicate skip,
/// and when the install completed.
///
/// Keeping it a distinct type is also what lets the marketplace fill in remote
/// identity later without changing a single service signature.
class ModOriginSeed {
  const ModOriginSeed({
    required this.provenance,
    this.archiveMd5,
    this.source,
    this.modId,
    this.modIdConfidence = OriginConfidence.unknown,
    this.name,
    this.file,
    this.versionConfidence = OriginConfidence.unknown,
    this.updatesDismissedUntil,
  });

  final OriginProvenance provenance;

  /// md5 of the archive this came from, when there was one.
  ///
  /// Null for a folder the user dragged in directly — there is no archive, and
  /// inventing a hash of the folder contents would be a different claim
  /// entirely (it would never match anything the remote publishes).
  final String? archiveMd5;

  /// Remote identity, when the caller had it.
  ///
  /// Filled by the native marketplace, which knows the mod id, file id, version
  /// and variant label before the first byte is fetched and so writes both
  /// confidences at `exact`. Null for a hand-supplied archive or folder, whose
  /// route to `exact` is an `archive_md5` match at resolution time instead.
  final String? source;
  final int? modId;
  final OriginConfidence modIdConfidence;

  /// The mod page's title, for `ModDownload.name`.
  final String? name;

  /// The file of the page that was downloaded, recorded on the layer by `ModDownload.withFile` at [versionConfidence].
  final GbFile? file;
  final OriginConfidence versionConfidence;

  /// For `ModDownload.updatesDismissedUntil`: set when the file taken sits below newer ones its page lists.
  final DateTime? updatesDismissedUntil;

  /// The layer this seed records for what it seeded: its page, file and archive md5, with [uid] and [files].
  ModDownload layer({String? uid, List<InstalledFile> files = const <InstalledFile>[]}) => ModDownload(
        uid: uid,
        modId: modId,
        modIdConfidence: modIdConfidence,
        name: name,
        versionConfidence: versionConfidence,
        archiveMd5: archiveMd5,
        updatesDismissedUntil: updatesDismissedUntil,
        files: files,
      ).withFile(file, confidence: versionConfidence);

  /// A seed for an archive the user supplied by hand.
  factory ModOriginSeed.importedArchive({String? archiveMd5}) =>
      ModOriginSeed(
        provenance: OriginProvenance.importedArchive,
        archiveMd5: archiveMd5,
      );

  /// A seed for a folder dragged in directly.
  static const ModOriginSeed importedFolder =
      ModOriginSeed(provenance: OriginProvenance.importedFolder);
}

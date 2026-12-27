import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gamebanana.dart';
import '../../models/mod_download.dart';
import '../../models/mod_ingest.dart';
import '../../models/mod_origin.dart';
import '../../models/origin_enums.dart';
import '../../services/installed_record.dart';
import '../../services/layer_moves.dart';
import '../../services/layer_store.dart';
import '../../services/mod_manager_service.dart';
import '../../services/origin_write.dart';
import '../../services/patch_order.dart';
import '../../services/update_apply/mod_activation_port.dart';
import '../../services/update_apply/update_applier.dart';
import '../../utils/member_names.dart' show modCharacterName;
import '../../utils/notifications.dart';
import '../../services/gamebanana/file_selection.dart';
import '../../services/gamebanana/remote_mod_metadata.dart';
import '../../services/log/logger.dart';
import '../../services/origin_resolution.dart';
import '../../services/origin_summary.dart';
import '../../services/patch_record.dart';
import '../../services/patch_removal.dart' show removablePatches;
import '../../services/update_check_run.dart';
import '../../utils/marketplace_providers.dart' show characterSkinsTreeOrEmpty;
import '../../utils/state_providers.dart';
import '../components/folder_downloads_summary.dart';
import '../components/resolve/file_choice_panel.dart';
import '../components/resolve/identity_search_panel.dart';
import '../components/resolve/resolve_fragments.dart';
import '../components/zenith_controls.dart';
import '../components/zenith_dialog.dart';
import 'companion_resolve_dialog.dart';
import 'resolve_origin_view.dart';

final Logger _log = Logger('metadata');

/// Binds one library folder to one remote mod and file.
///
/// Returns true when something was written, so the caller can rescan — the status slot is drawn from `ModInfo.origin`, which only a scan refreshes.
///
/// [gateway] is injected only by tests — see [ResolveOriginGateway].
Future<bool> showResolveOriginDialog(
  BuildContext context,
  ModInfo mod, {
  ResolveOriginGateway? gateway,
}) async =>
    await showResolveOriginDialogForResult(context, mod, gateway: gateway) !=
    null;

/// The same dialog, answering with what it saved: null when nothing was written.
///
/// [gateway] is injected only by tests — see [ResolveOriginGateway].
Future<ResolveOriginResult?> showResolveOriginDialogForResult(
  BuildContext context,
  ModInfo mod, {
  ResolveOriginGateway? gateway,
}) =>
    showDialog<ResolveOriginResult>(
      context: context,
      builder: (_) => ResolveOriginDialog(mod: mod, gateway: gateway),
    );

/// What a successful save in the resolve dialog did to the folder.
class ResolveOriginResult {
  const ResolveOriginResult({
    this.modId,
    this.pageName,
    this.markedNotFromGameBanana = false,
  });

  /// The mod page the folder is now bound to: its bottom layer's, which is the base's once a patch's base is named.
  /// Null for the answers that name none: "not from GameBanana", turning tracking back on,
  /// and "This is just one mod after all".
  final int? modId;

  /// That page's name, from the record the dialog already fetched.
  final String? pageName;

  /// The user answered "not from GameBanana / it's my own", which writes `tracking: off`.
  final bool markedNotFromGameBanana;
}

/// The local side of the dialog — everything it does that isn't a GameBanana request.
///
/// Production wraps the library service read through `modManagerServiceProvider`.
/// What the indirection buys is a test seam: a recorder stands in for the whole local side, so a widget test that mounts this dialog reaches no library at all.
class ResolveOriginGateway {
  const ResolveOriginGateway(this._service, {this._container});

  final Future<ModManagerService> _service;

  /// What a save that moves files reads the mod's state through and invalidates after it.
  final ProviderContainer? _container;

  Future<Directory?> _folderOf(String modId) async {
    final modsPath = (await _service).modsPath;
    if (modsPath == null || modsPath.isEmpty) return null;
    return Directory(path.join(modsPath, modId));
  }

  /// The copies the layers' stores hold and the folder as it stands, for planning a reorder in the dialog:
  /// `read` is null when the folder can't be found or read whole, and when `pending`, a reorder that stopped part-way left files that the next save puts back before it plans.
  Future<({LayerFolder? read, bool pending})> layerFacts(String modId) async {
    final folder = await _folderOf(modId);
    if (folder == null || !await folder.exists()) return (read: null, pending: false);
    const store = LayerStore();
    if (await store.hasJournal(folder)) return (read: null, pending: true);
    return (read: await store.readFolder(folder), pending: false);
  }

  /// Saves a new order of the patches with files, [order], moving the files it changes ([writePatchOrder]), with [update] as the record's transform;
  /// [opened] names the layers the dialog opened on. Runs inside the caller's write mark.
  Future<PatchOrderResult> writeOrder(
    String modId,
    ModOrigin? Function(ModOrigin? current) update, {
    required List<String> opened,
    required List<String> order,
  }) async {
    final mods = await _service;
    final folder = await _folderOf(modId);
    final container = _container;
    if (folder == null || container == null) return const PatchOrderResult(PatchOrderOutcome.folderMissing);
    final result = await writePatchOrder(
      applier: UpdateApplier(
        snapshots: container.read(snapshotServiceProvider),
        activation: ModManagerActivationPort(mods, leaveOff: (m) => leftOffAfterWrite(container, m)),
      ),
      modName: modId,
      modFolder: folder,
      opened: opened,
      order: order,
      record: () => mods.updateModOrigin(modId, update),
    );
    if (result.movedFiles) {
      // Read again whatever the stamp says: a rename keeps a file's times.
      mods.invalidateKeybinds(modId);
      container.invalidate(libraryProvider);
    }
    return result;
  }

  /// The oldest file in the mod folder, when the sidecar records no install date of its own.
  Future<DateTime?> installDateProxy(String modId) async =>
      (await _service).installDateProxy(modId);

  /// Applies one decision to the sidecar, re-reading it first.
  Future<OriginWriteResult> writeOrigin(
    String modId,
    ModOrigin? Function(ModOrigin? current) update,
  ) async =>
      (await _service).updateModOrigin(modId, update);

  /// The optional "also fill in what's missing" pass.
  Future<void> fillMetadata(String modId, RemoteModMetadata remote) async {
    await (await _service).applyRemoteMetadata([modId], remote);
  }
}

/// A row of step 3: a layer the folder records, at [index] in its stack as the dialog opened on it,
/// or a patch added in this dialog and not yet written.
typedef _PatchEntry = ({ModDownload download, int? index, CompanionNamed? staged});

/// Update tracking (board `TrackingModal`): **bind this folder to a remote mod and file**,
/// and record the patches copied into it by hand, in the order they go on.
///
/// Every rule about what an answer is allowed to claim lives in `services/origin_resolution.dart`; this is the surface around it.
/// Three things about the surface are decisions rather than layout, so they are recorded here:
///
/// - **Every suggestion says why.** A ranked list with no visible reason is indistinguishable from a ranked list with a wrong reason, and the user is the only one who can tell them apart.
/// - **Two escape hatches are always one click away.** "I don't know which" and "not from GameBanana" are not failure paths —
///   for most of a legacy library they are the *correct* answers, and burying them would make the dialog something to abandon rather than finish.
/// - **The content filter degrades to blur here, never to omit.** Elsewhere `hide` drops a flagged mod from the list;
///   doing that in a search the user is running to identify a mod they *already own* would make that mod permanently unresolvable, with no hint as to why.
///   Blurring keeps the setting's promise without breaking the screen.
///
/// The steps' parts are in `resolve_origin_view.dart`.
class ResolveOriginDialog extends ConsumerStatefulWidget {
  const ResolveOriginDialog({
    super.key,
    required this.mod,
    this.gateway,
  });

  final ModInfo mod;

  /// Injected only by tests — see [ResolveOriginGateway].
  final ResolveOriginGateway? gateway;

  @override
  ConsumerState<ResolveOriginDialog> createState() =>
      _ResolveOriginDialogState();
}

class _ResolveOriginDialogState extends ConsumerState<ResolveOriginDialog> {
  late final ResolveOriginGateway _gateway = widget.gateway ??
      ResolveOriginGateway(
        ref.read(modManagerServiceProvider.future),
        container: ProviderScope.containerOf(context, listen: false),
      );

  /// The identity currently on the table — from the sidecar, or whatever the user has since picked.
  /// Null puts step 1 in its search state, which [IdentitySearchPanel] owns entirely — including the seeded search it runs on the way in.
  int? _modId;

  /// The search result [_modId] was picked from, which names the submitter and the character the record does not.
  GbMod? _picked;

  /// The install date used for ranking and for the "I don't know which file" baseline.
  /// Probed when the sidecar has none, since a mod that never had a `source_url` was never walked by the offline backfill.
  DateTime? _installedAt;

  /// The record `fetchModRecord` returns — the request and cache entry the update dialog uses too.
  GbMod? _record;
  Object? _recordError;
  bool _loadingRecord = false;

  GbFile? _selectedFile;
  bool _selectionIsExact = false;

  /// Step 2's answer is "I don't know which file": on record when the dialog opened on it, or chosen here.
  /// One answer per layer, so it and a picked file replace each other.
  bool _dontKnow = false;

  bool _alsoFillMetadata = false;
  bool _saving = false;

  /// Step 3's patches added in this dialog, written with Save in the same transform as the rest; Cancel drops them.
  final List<CompanionNamed> _stagedAdds = [];

  /// Recorded patches the user took off the record here, by their index in the stack, written with Save.
  final Set<int> _removed = {};

  /// Step 3's rows in the order they go on: a recorded layer's index, or a [CompanionNamed] added here.
  late List<Object> _order;

  /// Why the last move in step 3 was refused, until the next one.
  String? _orderNote;

  /// The stores and the folder as the dialog opened, which step 3's moves are planned against.
  /// Null until read, and when they can't be or a reorder left part-way waits to be put back: a save that moves files then plans at the write alone.
  LayerFacts? _facts;

  /// Whether another write is changing this mod's files now, and what it said it is, as of the last build.
  bool _modBeingWritten = false;
  ModWriteKind? _runningWrite;

  /// "This is just one mod after all", staged in a patch-shaped folder with a base named and written with Save.
  bool _oneModAfterAll = false;

  ModOrigin? get _origin => widget.mod.origin;

  @override
  void initState() {
    super.initState();
    // **What the folder is** — its bottom layer. This dialog's identity step answers "which mod is this?", and a patch written on top of it does not change the answer.
    _modId = _origin?.base?.modId;
    _installedAt = _origin?.installedAt;
    _dontKnow = _dontKnowOnRecord;
    _order = [for (var i = 1; i < (_origin?.downloads.length ?? 0); i++) i];
    // A mod the user declared their own renders one notice and one button, and `build` shows nothing a mod page could fill in —
    // so fetching one is a round trip whose result can never be displayed.
    if (_origin?.tracking == OriginTracking.off) return;
    if (_modId case final id?) _loadRecord(id);
    if (_installedAt == null) _probeInstallDate();
    _lookUpPatchPages();
    if (filePatchOrder(_origin).length > 1) _readLayerFacts();
  }

  /// Reads what step 3's moves are planned against. A failure, or a reorder left part-way, leaves [_facts] null.
  /// A move made before they arrived, or one they no longer allow, snaps back with its reason, as it would have when made.
  Future<void> _readLayerFacts() async {
    try {
      final (:read, :pending) = await _gateway.layerFacts(widget.mod.id);
      final origin = _origin;
      if (!mounted || origin == null) return;
      if (pending || read == null) {
        // Planned against the record, a folder left part-way would refuse the very save that finishes it.
        setState(() => _facts = null);
        return;
      }
      setState(() {
        _facts = LayerFacts.ofFolder(origin, read);
        if (_plan?.refused.firstOrNull case final refusal?) {
          _order = _withFilePatchesAsRecorded(_order);
          _orderNote = _refusalNote(refusal, ref.read(knownModPagesProvider));
        }
      });
    } catch (e) {
      _log.warning('could not read the stores for the tracking dialog', error: e, fields: {'mod': widget.mod.id});
    }
  }

  /// [order] with the recorded patches with files back in their recorded order, each other row where it is.
  List<Object> _withFilePatchesAsRecorded(List<Object> order) {
    bool hasFiles(Object id) => id is int && _origin!.downloads[id].hasFileRecord;
    final recorded = [for (final id in order) if (hasFiles(id)) id as int]..sort();
    var next = 0;
    return [for (final id in order) hasFiles(id) ? recorded[next++] : id];
  }

  AppLocalizations get loc => context.loc;

  /// Fills in the install date for a mod whose sidecar has none.
  ///
  /// Runs **concurrently with the record fetch**, so it can land on either side of it — and the ranking it feeds is recomputed on every build, so the list itself always catches up.
  /// What does not catch up on its own is the *default selection*, which runs once when the record arrives.
  /// Nothing that preselects depends on the date today (a hash match and a single-file mod are both date-independent), so re-running it is insurance rather than a fix —
  /// but it costs a line, and the alternative is a rule whose correctness depends on how fast a folder walk finished.
  ///
  /// Guarded on nothing being selected yet, so a user who picked a row while the walk was still running keeps their choice.
  Future<void> _probeInstallDate() async {
    final probed = await _gateway.installDateProxy(widget.mod.id);
    if (!mounted || probed == null) return;
    setState(() => _installedAt = probed);
    if (_selectedFile == null) _applyDefaultSelection();
  }

  Future<void> _loadRecord(int modId) async {
    setState(() {
      _loadingRecord = true;
      _recordError = null;
      _record = null;
      _selectedFile = null;
    });
    try {
      final record =
          await fetchModRecord(ref.read(gameBananaClientProvider), modId);
      if (!mounted) return;
      keepModPages(ref, {modId: record});
      // A page picked since is the one on screen: this page's files must not be listed, or saved, under it.
      if (_modId != modId) return;
      setState(() {
        _record = record;
        _loadingRecord = false;
      });
      _applyDefaultSelection();
    } catch (e) {
      if (!mounted || _modId != modId) return;
      setState(() {
        _recordError = e;
        _loadingRecord = false;
      });
    }
  }

  /// The pages of step 3's patches that this session does not hold, one small request each,
  /// so their rows show a name, file and date.
  /// A failure is silent and leaves the saved name showing: nothing on the row depends on it.
  void _lookUpPatchPages() {
    final known = ref.read(knownModPagesProvider);
    for (final patch in _origin?.patches ?? const <ModDownload>[]) {
      final id = patch.modId;
      if (id == null || id == _modId || known.containsKey(id)) continue;
      fetchModRecord(ref.read(gameBananaClientProvider), id).then((record) {
        if (mounted) keepModPages(ref, {id: record});
      }).catchError((Object _) {});
    }
  }

  /// What the sidecar currently claims about the bottom layer: the row the file list marks as "on record".
  OriginSummary get _summary => summarizeOrigin(_origin);

  /// The folder's own install was a patch.
  bool get _patchShaped => _origin?.ingest?.patchShaped ?? false;

  /// A patch with nothing named under it: its one layer is the patch, listed in step 3,
  /// and steps 1 and 2 answer for it.
  bool get _needsBase => _origin?.needsBase ?? false;

  /// A patch-shaped folder with the mod it patches named: steps 1 and 2 answer for that base,
  /// and the folder's own layer is the patch directly on it.
  bool get _baseUnderPatch => _patchShaped && (_origin?.isMixed ?? false);

  /// Whether the dialog opened on an "I don't know which file" answer for the page step 1 names.
  bool get _dontKnowOnRecord {
    final base = _origin?.base;
    return base != null &&
        base.modId != null &&
        base.modId == _modId &&
        base.versionConfidence == OriginConfidence.assumedLatest &&
        base.baselineRemoteDate != null;
  }

  /// The date a fresh "I don't know which file" records, as `assumeCurrent` derives it: the install date, floored at the page's creation date.
  /// A base named under a patch takes the page's date alone, as the step that names it does, since the folder's install date is the patch's.
  DateTime? get _freshBaseline {
    final created = _record?.dateAdded;
    if (_baseUnderPatch) return created;
    return OriginResolution.datedBaseline(_installedAt ?? _origin?.installedAt, created);
  }

  /// The date step 2's "I don't know which file" answer compares against.
  /// On record, the stored baseline, floored at the page's creation date as the update check floors it;
  /// chosen here, the one it will record.
  DateTime? get _datedDate => _dontKnowOnRecord
      ? OriginResolution.datedBaseline(_origin!.base!.baselineRemoteDate, _record?.dateAdded)
      : _freshBaseline;

  /// Step 3's patches in the order they go on: the recorded ones not taken off, and the ones added here.
  List<_PatchEntry> get _patches {
    final origin = _origin;
    return [
      for (final id in _order)
        if (id is int)
          (download: origin!.downloads[id], index: id, staged: null)
        else if (id is CompanionNamed)
          (download: id.companion, index: null, staged: id),
    ];
  }

  /// Whether the recorded patches are still in the order they were recorded in.
  bool get _inRecordedOrder {
    final recorded = [for (final id in _order) if (id is int) id];
    for (var i = 1; i < recorded.length; i++) {
      if (recorded[i] < recorded[i - 1]) return false;
    }
    return true;
  }

  bool get _hasLayerChange => _stagedAdds.isNotEmpty || _removed.isNotEmpty || !_inRecordedOrder;

  /// The uids of the recorded patches with files in step 3's order, or null when one has no uid.
  List<String>? get _stagedFileOrder {
    final origin = _origin;
    if (origin == null) return null;
    final order = <String>[];
    for (final id in _order) {
      if (id is! int || !origin.downloads[id].hasFileRecord) continue;
      final uid = origin.downloads[id].uid;
      if (uid == null) return null;
      order.add(uid);
    }
    return order;
  }

  /// The uid of every layer the dialog opened on, or null when one has none.
  List<String>? get _openedUids {
    final uids = [for (final download in _origin?.downloads ?? const <ModDownload>[]) download.uid];
    return uids.contains(null) ? null : uids.cast<String>();
  }

  /// Whether step 3 puts the recorded patches with files in a new order.
  /// Such a save always goes through the write that moves files, which plans against the folder as it is then and records the order alone when nothing moves.
  bool get _fileOrderChanged {
    final origin = _origin;
    if (origin == null) return false;
    final staged = [for (final id in _order) if (id is int && origin.downloads[id].hasFileRecord) id];
    for (var i = 1; i < staged.length; i++) {
      if (staged[i] < staged[i - 1]) return true;
    }
    return false;
  }

  /// What saving step 3's order would move, from the stores as the dialog opened, for the line under the list and the snap-back:
  /// null while they are unread or unreadable, and when the patches with files are in their recorded order.
  LayerMovePlan? get _plan {
    final facts = _facts;
    final order = _stagedFileOrder;
    if (facts == null || order == null || !_fileOrderChanged) return null;
    return planReorder(facts, order);
  }

  /// Whether Save waits for another write: a save that changes the order of the patches with files does.
  bool get _blockedByWrite => _modBeingWritten && _fileOrderChanged;

  /// Whether [patch] is the one `ingest.patch_files` belongs to, the list from before each layer had its own.
  /// Such a record holds one patch, the one directly on the base. A layer named by hand in step 3 never wrote files,
  /// so the list is never its; a patch-shaped folder's own layer is the patch the list was written for.
  bool _holdsOlderFileList(_PatchEntry patch) {
    final origin = _origin;
    if (origin == null || patch.index != 1) return false;
    if ((origin.ingest?.patchFiles ?? const <String>[]).isEmpty) return false;
    if (origin.patches.any((layer) => layer.hasFileRecord)) return false;
    return _patchShaped || patch.download.modIdConfidence != OriginConfidence.user;
  }

  /// Whether step 3's first row stays first: the folder's own patch in a patch-shaped folder,
  /// and the patch the older file list belongs to.
  /// Both are known by being the layer directly on the base, so moving another under it would lose which one it is.
  bool get _firstStaysFirst {
    if (_baseUnderPatch) return true;
    final patches = _patches;
    return patches.isNotEmpty && _holdsOlderFileList(patches.first);
  }

  /// Whether updating the mod after Save would take step 3's patches' files out of the folder:
  /// no patch left on record has a list of its files, and no older list names them either.
  bool get _updateFlattensPatches {
    final patches = _patches;
    if (patches.isEmpty || patches.any((patch) => patch.download.hasFileRecord)) return false;
    return (_origin?.ingest?.patchFiles ?? const <String>[]).isEmpty;
  }

  /// The files step 3's patches record, which the base's file picker greys and never selects.
  Set<int> get _heldFileIds => {
        for (final patch in _patches)
          ?patch.download.fileId,
      };

  /// The file the base will record: the picked row, else the one on record while step 1 still names that page and step 2 is not "I don't know which file".
  int? get _baseFileId =>
      _selectedFile?.idRow ?? (_modId == _origin?.base?.modId && !_dontKnow ? _origin?.base?.fileId : null);

  /// Selects the row the block already names, or failing that whatever the resolution rule says may be preselected — a banked-hash match or a mod with exactly one file.
  /// A merely *suggested* row is left unselected on purpose: guesses may inform, never drive. Nothing is selected while step 2's answer is "I don't know which file".
  ///
  /// **The recorded file comes first, and it is not a suggestion.**
  /// Opening on a mod the user had already resolved, with nothing selected, would leave the dialog unable to state its own subject's answer, so it is selected *and says why*:
  /// every selected row carries a chip naming what put it there, so "on record" and "our best guess" cannot be mistaken for one another.
  void _applyDefaultSelection() {
    if (_dontKnow) return;
    if (_summary.fileId case final recorded? when _modId == _origin?.base?.modId) {
      for (final candidate in _resolution.candidates) {
        if (candidate.file.idRow != recorded) continue;
        setState(() {
          _selectedFile = candidate.file;
          // The recorded tier is preserved by `pickFile` rather than re-derived here; a hash match on the same row still reports itself as exact.
          _selectionIsExact = candidate.isExact;
        });
        return;
      }
    }
    // Staged "one mod after all" shows only what is on record.
    if (_oneModAfterAll) return;
    final preselected = _resolution.preselected;
    // Never a file a patch on the base records, even as the page's only file:
    // the panel greys it, and Save would write it on the base too.
    if (preselected == null || _heldFileIds.contains(preselected.file.idRow)) return;
    setState(() {
      _selectedFile = preselected.file;
      _selectionIsExact = preselected.isExact;
    });
  }

  /// The page's files ranked for the folder.
  /// A base named under a patch is ranked with no folder name or install date, since both are the patch's.
  FileResolution get _resolution {
    final record = _record;
    if (record == null) return FileResolution.empty;
    final base = _baseUnderPatch;
    return rankResolveCandidates(
      files: record.allFiles,
      folderName: base ? '' : widget.mod.name,
      installedAt: base ? null : _installedAt,
      archiveMd5: _origin?.base?.archiveMd5,
    );
  }

  // ------------------------------------------------------------------ saving

  /// Whether the identity itself needs writing, as opposed to only the file.
  ///
  /// False when the sidecar already names this mod at a tier the user or a download established —
  /// then the only decision being written is the file, and [OriginResolution.pickFile]'s guard stays live:
  /// if the sidecar was rebound while this dialog was open, the write abandons instead of attaching a file id to somebody else's mod.
  bool get _identityNeedsWrite {
    final base = _origin?.base;
    if (base == null || base.modId != _modId) return true;
    return base.modIdConfidence != OriginConfidence.user &&
        base.modIdConfidence != OriginConfidence.exact;
  }

  /// Whether Save would change anything on disk.
  ///
  /// A file selection counts unless it re-states exactly what is already recorded, at the same tier.
  /// That exception arrives with the recorded row being preselected: without it Save is live the moment the dialog opens on an already-resolved mod,
  /// and pressing it rewrites the block byte-for-byte, closes and triggers a rescan — which reads as though it did something.
  ///
  /// **Asked of the write path rather than re-derived**, by running the same transform Save would and comparing the result to what is on record.
  /// The two must not be able to disagree, and the cases where they could are not obvious ones:
  /// re-picking a row recorded at `inferred` looks like a no-op but is the confirmation that tier is waiting for, while re-picking one recorded at `exact` genuinely changes nothing.
  /// `ModOrigin` has value equality, so this costs a comparison.
  ///
  /// "I don't know which file" counts unless it is the answer on record. A patch added, taken off or moved in step 3,
  /// and "This is just one mod after all", are always something to save,
  /// which is what makes step 3 usable on a mod whose page and file are already confirmed.
  bool get _hasSomethingToSave {
    if (_hasLayerChange || _oneModAfterAll) return true;
    if (_identityNeedsWrite) return true;
    if (_origin?.installedAt == null && _installedAt != null) return true;
    if (_dontKnow) return !_dontKnowOnRecord;
    return _fileChoiceChanges;
  }

  /// Whether the file picked in step 2 would change what is on record.
  bool get _fileChoiceChanges {
    final file = _selectedFile;
    if (file == null) return false;
    final origin = _origin;
    final modId = _modId;
    if (origin == null || modId == null) return true;
    final next = OriginResolution.pickFile(origin, modId: modId, file: file, exact: _selectionIsExact);
    if (next == null) return false;
    // The file's name and upload date are copies for display: a re-pick that only fills them in saves nothing.
    final recorded = origin.base;
    return next.withBase(
          (base) => base.withFileFacts(fileName: recorded?.fileName, fileUploadedAt: recorded?.fileUploadedAt),
        ) !=
        origin;
  }

  /// Whether the folder's bottom layer names a page: the dialog saves with Save rather than Start tracking.
  bool get _tracked => _origin?.base?.modId != null;

  /// Whether Start tracking waits for step 2: a mod not tracked yet starts with a file or "I don't know which file",
  /// never with a page alone, since a page with neither has nothing the update check can compare.
  bool get _startWaitsForFile => !_tracked && !_oneModAfterAll && !_dontKnow && _selectedFile == null;

  /// Whether naming the base waits for step 2, by the same rule as Start tracking:
  /// the folder's own layer has no file or date on record for the page step 1 names, and step 2 is not answered here.
  /// Naming writes steps 1 and 2 too, so it never writes a file the user has not seen picked.
  bool get _namingWaitsForFile {
    final own = _origin?.base;
    final answeredOnRecord =
        own != null && own.modId == _modId && (own.fileId != null || own.baselineRemoteDate != null);
    return !answeredOnRecord && !_dontKnow && _selectedFile == null;
  }

  /// Live when there is something to write. With no page loaded, only step 3's changes can be written,
  /// and only while step 1 still names the page on record: a × on a record needs no network.
  bool get _canSave {
    if (_saving || _modId == null || _blockedByWrite) return false;
    if (_record == null) return (_hasLayerChange || _oneModAfterAll) && _modId == _origin?.base?.modId;
    if (_startWaitsForFile) return false;
    return _hasSomethingToSave;
  }

  /// The footer's line. While another write holds back a save that moves files, it names that write.
  /// "I don't know which file" names the date updates are found after.
  /// Otherwise it asks for a file while a loaded page waits for one: on a new mod until step 2 is answered,
  /// on a tracked one while none is on record and nothing else is staged.
  /// It says that tracked mods are checked while there is something to save or the answers are complete,
  /// and nothing while the page loads or failed to.
  /// With "This is just one mod after all" staged, steps 1 and 2 are not written, so their answer is not named.
  String? get _status {
    if (_blockedByWrite && !_saving) {
      return loc.t(switch (_runningWrite) {
        ModWriteKind.update => 'mods.resolve.step3_busy_update',
        ModWriteKind.reinstall => 'mods.resolve.step3_busy_reinstall',
        ModWriteKind.patchInstall => 'mods.resolve.step3_busy_patch_install',
        ModWriteKind.takeOut => 'mods.resolve.step3_busy_take_out',
        ModWriteKind.restore => 'mods.resolve.step3_busy_restore',
        ModWriteKind.reorder => 'mods.resolve.step3_busy_reorder',
        null => 'mods.resolve.step3_busy',
      });
    }
    if (_dontKnow && !_oneModAfterAll) {
      return switch (_datedDate) {
        final date? => loc.t('mods.resolve.status_dated', params: {'date': formatResolveDate(date)}),
        null => null,
      };
    }
    // A date on record is not a file: with the dated card put away, step 2 is unanswered again.
    final fileAnswered = _modId == _origin?.base?.modId &&
        _summary.version != VersionSummary.none &&
        _summary.version != VersionSummary.dateOnly;
    final waiting = _startWaitsForFile ||
        (_tracked && _selectedFile == null && !_hasLayerChange && !_oneModAfterAll && !fileAnswered);
    if (_record != null && !_loadingRecord && waiting) return loc.t('mods.resolve.status_pick');
    if (_canSave) return loc.t('mods.resolve.status_ready');
    if (_record == null || _loadingRecord) return null;
    return loc.t('mods.resolve.status_ready');
  }

  /// What Save answers: it writes `mod_id`, so the caller learns the page.
  ResolveOriginResult get _boundOutcome =>
      ResolveOriginResult(modId: _modId, pageName: _record?.name);

  /// What steps 1 and 2 say about the bottom layer, as a transform:
  /// the page, the install date when the block has none, and the picked file or "I don't know which file".
  /// The identity when nothing was answered, and while the page loads or after it failed to:
  /// Save and the naming card both wait for a loaded page then, unless step 1 still names the page on record.
  ModOrigin? Function(ModOrigin? current) _answer() {
    final modId = _modId;
    if (modId == null || _record == null) return (current) => current;
    final file = _dontKnow ? null : _selectedFile;
    final exact = _selectionIsExact;
    final identityNeedsWrite = _identityNeedsWrite;
    final installedAt = _installedAt;
    final name = _pageName(modId) ?? _picked?.name;
    final dated = _dontKnow && !_dontKnowOnRecord;
    final baseUnderPatch = _baseUnderPatch;
    final created = _record?.dateAdded;

    return (current) {
      var next = identityNeedsWrite ? OriginResolution.bind(current, modId, name: name) : current;
      // Recorded even when the user changed nothing about it, because a folder bound for the first time has no install date of its own —
      // and the "I don't know which file" baseline and the file ranking both need one.
      if (next != null && next.installedAt == null && installedAt != null) {
        next = next.copyWith(
          installedAt: installedAt,
          installedAtIsProxy: true,
        );
      }
      if (dated) {
        if (!baseUnderPatch) {
          return OriginResolution.assumeCurrent(next, installedAt: installedAt, remoteCreatedAt: created);
        }
        if (next == null || created == null) return null;
        return next.withBase((download) => download.withDateOnly(created));
      }
      if (file != null) next = OriginResolution.pickFile(next, modId: modId, file: file, exact: exact);
      return next;
    };
  }

  /// Writes [answer], what steps 1 and 2 say, in one transform with step 3's staged changes.
  ///
  /// The removals go first, so a file a removed patch held is free for [answer] to pick;
  /// then the answer; then the patches in step 3's order, the added ones among them. A patch added here records no files.
  /// A new order that changes which patch's file is in place moves those files first ([ResolveOriginGateway.writeOrder]), with this transform as its record.
  /// [baseUnder] is the mod a patch with no base named applies to, inserted under the folder's own layer once the answer is on it.
  /// "This is just one mod after all" takes the base off last, and clears `ingest.patch_files` unless a patch left has a list of its own files to derive it from:
  /// the list it held named the folder's own files as a patch, and the next update would set them aside.
  Future<void> _writeAnswer(
    ModOrigin? Function(ModOrigin? current) answer, {
    ModDownload? baseUnder,
    bool fillMetadata = true,
    ResolveOriginResult? outcome,
  }) {
    final layered = _hasLayerChange;
    final order = [..._order];
    final dropBase = _oneModAfterAll;
    final restack = layered || dropBase || baseUnder != null;
    return _write(
        fillMetadata: fillMetadata && !dropBase,
        outcome: outcome ?? _boundOutcome,
        movesFiles: _fileOrderChanged, (current) {
      if (!restack) return answer(current);
      if (!_stackUnchanged(current)) return null;
      final kept = [for (final id in order) if (id is int) current!.downloads[id]];
      final answered = answer(layered && current != null ? current.withPatches(kept) : current);
      if (answered == null) return null;
      var next = !layered
          ? answered
          : answered.withPatches([
              for (final id in order)
                if (id is int) current!.downloads[id] else if (id is CompanionNamed) id.companion,
            ]);
      if (baseUnder != null) next = next.withBaseInserted(baseUnder);
      if (dropBase) {
        next = next.withoutBase().copyWith(
              ingest: (next.ingest ?? const ModIngest()).copyWith(patchShaped: false, patchFiles: const <String>[]),
            );
      }
      return withRebuiltPatchFiles(next);
    });
  }

  /// Whether [current] still holds the stack this dialog opened on.
  /// A layer added meanwhile (a queued patch install) would be replaced or duplicated by an answer about the old one,
  /// and step 3's rows name the recorded layers by their place in it.
  bool _stackUnchanged(ModOrigin? current) {
    final opened = _origin;
    if (current == null || opened == null) {
      return (current?.downloads.isEmpty ?? true) && (opened?.downloads.isEmpty ?? true);
    }
    return _sameLayers(current, opened);
  }

  /// Save or Start tracking.
  /// With "This is just one mod after all" staged, steps 1 and 2 are about the base that comes off,
  /// so only step 3 is written.
  Future<void> _save() async {
    if (_modId == null) return;
    if (_oneModAfterAll) return _writeAnswer((current) => current, outcome: const ResolveOriginResult());
    await _writeAnswer(_answer());
  }

  /// **Never fills metadata**, whatever the checkbox says, and writes none of step 3's staged patches:
  /// the mod is declared not from GameBanana, so neither its page's data nor its patches' pages are watched.
  ///
  /// The checkbox sits above this button in the same scrolling column, so ticking "download the description" and then answering "actually, not from GameBanana" is an ordinary thing to do —
  /// and honouring both would write that mod page's description, gallery and tags into a mod the user has just declared isn't from there.
  Future<void> _stopTracking() => _write(
        (current) => OriginResolution.stopTracking(current),
        fillMetadata: false,
        outcome: const ResolveOriginResult(markedNotFromGameBanana: true),
      );

  Future<void> _resumeTracking() => _write(
        (current) =>
            current == null ? null : OriginResolution.resumeTracking(current),
        fillMetadata: false,
      );

  /// Runs one decision through the write path and closes on success.
  ///
  /// The transform is applied to the sidecar **as it is on disk now**, not to the block this dialog was opened with — see `ModMetadataRepository.updateOrigin`.
  /// [fillMetadata] gates the optional fill on top of the checkbox: only the answers that *endorse* the mod page may pull data from it.
  /// [outcome] is what the dialog answers its caller once the write lands.
  /// [movesFiles] is a save that changes the order of the patches with files: it runs as the write that moves files,
  /// which no other write of the mod may be running beside, checked again here, and which names its layers by uid, so a stack the dialog holds without them declines.
  Future<void> _write(
    ModOrigin? Function(ModOrigin? current) update, {
    bool fillMetadata = true,
    ResolveOriginResult outcome = const ResolveOriginResult(),
    bool movesFiles = false,
  }) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final opened = _openedUids;
    final fileOrder = movesFiles ? _stagedFileOrder : null;
    // Nothing awaits between this read and the write's mark, so no other write can start in between.
    if (movesFiles && container.read(modWritesInProgressProvider).contains(widget.mod.id)) {
      setState(() {
        _modBeingWritten = true;
        _runningWrite = container.read(modWriteKindsProvider)[widget.mod.id]?.lastOrNull;
      });
      return;
    }
    if (movesFiles && (fileOrder == null || opened == null)) {
      context.notify.error(
        loc.t('mods.resolve.save_failed_title'),
        body: loc.t('mods.resolve.save_declined', params: {'mod': widget.mod.name}),
        characterId: widget.mod.characterId,
      );
      return;
    }
    setState(() => _saving = true);
    final ({bool ok, String? failure, String? partWay}) result;
    if (fileOrder == null || opened == null) {
      final written =
          await whileWritingMod(container, widget.mod.id, () => _gateway.writeOrigin(widget.mod.id, update));
      result = (ok: written.ok, failure: _failureOf(written), partWay: null);
    } else {
      final written = await whileWritingMod(
        container,
        widget.mod.id,
        kind: ModWriteKind.reorder,
        () => _gateway.writeOrder(widget.mod.id, update, opened: opened, order: fileOrder),
      );
      result = (ok: written.ok, failure: _orderFailureOf(written), partWay: _orderPartWay(written));
    }
    final ok = result.ok;

    if (ok && fillMetadata && _alsoFillMetadata && _record != null) {
      // Best-effort and deliberately not gating the result: the tracking data is what the user came here to set, and a failed gallery fetch must not read as a failed resolve.
      // The fill rule is "fill absence, never displace", so it cannot damage what the mod already had either.
      //
      // The one step that fetches the full mod page: the description, tags, category and gallery are not what `Mod/Multi` is asked for, and the description is most of a profile's size.
      try {
        final profile = await ref
            .read(gameBananaClientProvider)
            .modProfile(_record!.idRow);
        await _gateway.fillMetadata(
          widget.mod.id,
          RemoteModMetadata.fromMod(profile, tree: await characterSkinsTreeOrEmpty(container)),
        );
      } catch (e) {
        _log.warning('could not fill from the mod page', error: e, fields: {'mod': widget.mod.id});
      }
    }

    if (ok) {
      // **A verdict outlives the block it was computed from, and must not.**
      // The update dialog skips re-checking when one is stored, so a folder rebound or given a second identity here would go on showing an answer about what it used to be.
      // Dropping it makes the next open ask again.
      final checks = ref.read(modUpdateChecksProvider.notifier);
      checks.state = {...checks.state}..remove(widget.mod.id);
    }

    if (!mounted) return;
    if (!ok) {
      setState(() => _saving = false);
      // Files may have moved and come back, or a copy gone: the next move is planned on the folder as it is.
      if (fileOrder != null) _readLayerFacts();
      // Some files are where the new order puts them, so this is the change happening in part.
      if (result.partWay case final body?) {
        context.notify.warning(
          loc.t('mods.resolve.save_order_partial_title'),
          body: body,
          characterId: widget.mod.characterId,
        );
        return;
      }
      context.notify.error(
        loc.t('mods.resolve.save_failed_title'),
        body: result.failure ?? loc.t('mods.resolve.save_failed', params: {'mod': widget.mod.name}),
        characterId: widget.mod.characterId,
      );
      return;
    }
    Navigator.of(context).pop(outcome);
  }

  /// The failure card's body for a write of the record alone.
  String? _failureOf(OriginWriteResult result) => switch (result) {
        OriginWriteResult.written => null,
        OriginWriteResult.declined => loc.t('mods.resolve.save_declined', params: {'mod': widget.mod.name}),
        OriginWriteResult.folderMissing => loc.t('mods.resolve.save_missing', params: {'mod': widget.mod.name}),
        OriginWriteResult.writeFailed => loc.t('mods.resolve.save_failed', params: {'mod': widget.mod.name}),
      };

  /// The failure card's body for a save that moves files; one that stopped part-way has a warning of its own.
  String? _orderFailureOf(PatchOrderResult result) {
    final mod = widget.mod.name;
    return switch (result.outcome) {
      PatchOrderOutcome.written || PatchOrderOutcome.partial || PatchOrderOutcome.unfinished => null,
      PatchOrderOutcome.declined => loc.t('mods.resolve.save_declined', params: {'mod': mod}),
      PatchOrderOutcome.folderMissing => loc.t('mods.resolve.save_missing', params: {'mod': mod}),
      PatchOrderOutcome.writeFailed => loc.t('mods.resolve.save_failed', params: {'mod': mod}),
      PatchOrderOutcome.failed => loc.t('mods.resolve.save_order_failed', params: {'mod': mod}),
      PatchOrderOutcome.unreadable => loc.t('mods.resolve.save_order_unreadable', params: {'mod': mod}),
      PatchOrderOutcome.refused => loc.t('mods.resolve.save_order_missing', params: {
          'mod': mod,
          'a': _layerName(result.refusal!.uid, ref.read(knownModPagesProvider)),
          'file': _fileName(result.refusal!.path),
        }),
    };
  }

  /// The warning's body for a save that moves files and left some where the new order puts them: this one stopped part-way, or an earlier one still could not be finished.
  /// Either way the mod is left off.
  String? _orderPartWay(PatchOrderResult result) => switch (result.outcome) {
        PatchOrderOutcome.partial => loc.plural('mods.resolve.save_order_partial', result.notPutBack,
            params: {'mod': widget.mod.name, 'count': '${result.notPutBack}'}),
        PatchOrderOutcome.unfinished => loc.t('mods.resolve.save_order_unfinished', params: {'mod': widget.mod.name}),
        _ => null,
      };

  /// [uid]'s layer as step 3 names it, with its file when another layer is from the same page, as its row shows it.
  String _layerName(String uid, Map<int, GbMod> pages) {
    final download = _origin?.layerByUid(uid);
    if (download == null) return uid;
    final page = pages[download.modId];
    final name = downloadName(loc, download, folderName: widget.mod.name, fetched: page?.name);
    return layerLine(name, sharedPageFile(_origin, download, page: page));
  }

  /// [relativePath]'s file name, without its folders.
  static String _fileName(String relativePath) => relativePath.split('/').last;

  // ---------------------------------------------------------------- step 2

  void _chooseDontKnow() => setState(() {
        _dontKnow = true;
        _selectedFile = null;
        _selectionIsExact = false;
      });

  void _pickFileInstead() {
    setState(() => _dontKnow = false);
    _applyDefaultSelection();
  }

  // ---------------------------------------------------------------- step 3

  /// Opens the picker for a patch to add on top, and stages what it names.
  ///
  /// Refused before it can be staged: a file any layer of the folder already holds (both pickers grey the other's),
  /// and a page already recorded as a patch, since the two would then share a key and neither could be updated.
  /// The base's own page is offered: a patch from it is a patch like any other.
  Future<void> _addPatch() async {
    final outcome = await showCompanionResolveDialog(
      context,
      modName: widget.mod.name,
      placement: CompanionPlacement.onTop,
      characterId: widget.mod.characterId,
      heldFileIds: {?_baseFileId, ..._heldFileIds},
      refusedPageIds: {
        for (final patch in _patches)
          ?patch.download.modId,
      },
    );
    if (outcome is! CompanionNamed || !mounted) return;
    setState(() {
      _stagedAdds.add(outcome);
      _order.add(outcome);
    });
  }

  void _removePatch(_PatchEntry patch) => setState(() {
        _orderNote = null;
        if (patch.staged case final added?) {
          _stagedAdds.remove(added);
          _order.remove(added);
        } else if (patch.index case final index?) {
          _removed.add(index);
          _order.remove(index);
        }
      });

  /// Moves step 3's row at [from] to [to], unless the new order needs a copy of a file no store holds:
  /// then the rows stay as they were, with a line that says which copy is missing.
  void _movePatch(int from, int to, Map<int, GbMod> pages) {
    final before = [..._order];
    _order.insert(to, _order.removeAt(from));
    final refusal = _plan?.refused.firstOrNull;
    setState(() {
      if (refusal == null) {
        _orderNote = null;
        return;
      }
      _order = before;
      _orderNote = _refusalNote(refusal, pages);
    });
  }

  /// The line that says why a move snapped back.
  String _refusalNote(LayerRefusal refusal, Map<int, GbMod> pages) => loc.t('mods.resolve.step3_order_refused', params: {
        'a': _layerName(refusal.uid, pages),
        'file': _fileName(refusal.path),
        'b': _layerName(refusal.over, pages),
      });

  /// What Save will swap, for the line under step 3's list, or null when the staged order changes no file in place.
  String? _swapLine(Map<int, GbMod> pages) {
    final swaps = _plan?.swaps ?? const <LayerSwap>[];
    if (swaps.isEmpty) return null;
    if (swaps.length > 1) {
      final count = swaps.fold(0, (sum, swap) => sum + swap.paths.length);
      return loc.plural('mods.resolve.step3_swaps', count, params: {'count': '$count'});
    }
    final swap = swaps.single;
    final params = {
      'a': _layerName(swap.now, pages),
      'b': _layerName(swap.was, pages),
      'file': _fileName(swap.paths.firstWhere((path) => path.toLowerCase().endsWith('.ini'), orElse: () => swap.paths.first)),
    };
    if (swap.paths.length == 1) return loc.t('mods.resolve.step3_swap', params: params);
    final others = swap.paths.length - 1;
    return loc.plural('mods.resolve.step3_swap_more', others, params: {...params, 'count': '$others'});
  }

  /// Stages "This is just one mod after all", and puts steps 1 and 2 back to what is on record,
  /// so the locked steps show what stays rather than a page or file Save will not write.
  /// "Keep it" restores none of it: the user picks again.
  void _stageOneModAfterAll() {
    final recorded = _origin?.base?.modId;
    final reload = recorded != null && _modId != recorded;
    setState(() {
      _oneModAfterAll = true;
      _modId = recorded;
      _picked = null;
      _dontKnow = _dontKnowOnRecord;
      _selectedFile = null;
      _selectionIsExact = false;
    });
    if (reload) {
      _loadRecord(recorded);
    } else if (_record != null) {
      _applyDefaultSelection();
    }
  }

  /// Names what this folder's patch applies to, and **inserts it underneath**,
  /// in one write with steps 1 and 2's answer for the folder's own layer.
  ///
  /// Written when the step that names it closes rather than at Save: this is a decision about a different download,
  /// and making the user press Save afterwards invites them to close the dialog believing they already had.
  /// Not the page fill: that is a statement about the page step 1 names.
  /// It answers with the base's page, which settles the mod's row in the bulk resolution list.
  Future<void> _nameTheBase() async {
    final origin = _origin;
    if (origin == null || _namingWaitsForFile) return;
    final outcome = await showCompanionResolveDialog(
      context,
      modName: widget.mod.name,
      characterId: widget.mod.characterId,
      // The files the folder's own layer records or is about to, so none is named as the one under it.
      // A page is never refused: the patch's own page can be its base.
      heldFileIds: {
        for (final download in origin.downloads)
          ?download.fileId,
        if (!_dontKnow) ?_selectedFile?.idRow,
      },
    );
    if (outcome is! CompanionNamed || !mounted) return;
    await _writeAnswer(
      _answer(),
      baseUnder: outcome.companion,
      fillMetadata: false,
      outcome: ResolveOriginResult(modId: outcome.companion.modId, pageName: outcome.modName),
    );
  }

  /// Whether [a] and [b] hold the same layers: by uid where both layers have one, else by page and file.
  static bool _sameLayers(ModOrigin a, ModOrigin b) {
    if (a.downloads.length != b.downloads.length) return false;
    for (var i = 0; i < a.downloads.length; i++) {
      final (x, y) = (a.downloads[i], b.downloads[i]);
      if (x.uid != null && y.uid != null) {
        if (x.uid != y.uid) return false;
      } else if (x.modId != y.modId || x.fileId != y.fileId) {
        return false;
      }
    }
    return true;
  }

  /// The title of [modId]'s page, when this dialog holds that page.
  String? _pageName(int modId) =>
      _record?.idRow == modId ? _record?.name : null;

  // ------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    _modBeingWritten = ref.watch(modWritesInProgressProvider).contains(widget.mod.id);
    _runningWrite = ref.watch(modWriteKindsProvider)[widget.mod.id]?.lastOrNull;
    final off = _origin?.tracking == OriginTracking.off;
    final tracked = _origin?.base?.modId != null;
    final character = modCharacterName(widget.mod, loc);
    final badge = off
        ? ZenithBadge(label: loc.t('library.card.local'), tone: palette.badgeNeutral)
        // As the library card: a patch with no base named and no page of its own reads Not tracked.
        : _needsBase && tracked
            ? ZenithBadge(label: loc.t('library.card.base_unknown'), tone: palette.badgeInfo)
            : tracked
                ? ZenithBadge(label: loc.t('mods.resolve.badge_tracked'), tone: palette.badgeTracked)
                : ZenithBadge(label: loc.t('library.card.not_tracked'), tone: palette.badgeNeutral);

    return ZenithDialog.sectioned(
      width: 760,
      maxHeight: 850,
      headerDivider: true,
      title: loc.t('mods.resolve.title_plain'),
      subtitleWidget: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('${widget.mod.name} · $character', style: text.bodyMedium?.copyWith(color: palette.text2)),
          badge,
        ],
      ),
      busy: _saving,
      bodyPadding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      footerStart: switch (off ? null : _status) {
        final status? => Text(status, style: text.bodySmall?.copyWith(color: palette.text2)),
        null => null,
      },
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(loc.t('mods.resolve.cancel')),
        ),
        if (off)
          FilledButton(
            onPressed: _saving ? null : _resumeTracking,
            child: Text(loc.t('mods.resolve.resume_tracking')),
          )
        else
          FilledButton(
            // Disabled when there is nothing left to record — the identity is already confirmed and no file has been picked.
            // Enabled, it would write the block back byte-for-byte, close, and trigger a rescan, which reads as though it did something.
            onPressed: _canSave ? _save : null,
            child: Text(loc.t(tracked ? 'mods.resolve.save' : 'mods.resolve.start')),
          ),
      ],
      body: off
          ? resolveNotice(context, loc.t('mods.resolve.tracking_off'), Icons.notifications_off_outlined, colour: palette.text3)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 22,
              children: [
                if (!tracked) Text(loc.t('mods.resolve.intro'), style: text.bodyMedium?.copyWith(color: palette.text2)),
                _pageStep(),
                if (_record != null) _fileStep(),
                // While the page loads and after it fails too: its rows and × read only the record.
                if (_modId != null) _patchStep(),
                if (_record != null)
                  ResolveCheckCard(
                    value: _alsoFillMetadata,
                    // Staged "one mod after all" takes off the base whose page this would fill from.
                    onChanged: _saving || _oneModAfterAll ? null : (v) => setState(() => _alsoFillMetadata = v),
                    title: loc.t('mods.resolve.download_info'),
                    note: loc.t('mods.resolve.download_info_note', params: {'mod': widget.mod.name}),
                  ),
                // Offered with no page and with a page that will not load, because it needs nothing from one:
                // "it's my own" is a statement about the folder.
                ResolveHatch(
                  icon: Icons.notifications_off_outlined,
                  label: loc.t('mods.resolve.not_gamebanana'),
                  hint: loc.t('mods.resolve.not_gamebanana_hint'),
                  onPressed: _saving ? null : _stopTracking,
                ),
              ],
            ),
    );
  }

  Widget _pageStep() {
    final modId = _modId;
    if (modId == null) {
      return ResolveStep(
        number: 1,
        title: loc.t('mods.resolve.step1_title'),
        children: [
          IdentitySearchPanel(
            seed: widget.mod.name,
            onPicked: (id, result) {
              setState(() {
                _modId = id;
                _picked = result;
              });
              _loadRecord(id);
            },
          ),
        ],
      );
    }
    final record = _record;
    // Staged "one mod after all" writes only step 3, so steps 1 and 2 take no answer meanwhile.
    final locked = _saving || _oneModAfterAll;
    return ResolveStep(
      number: 1,
      done: record != null,
      tick: true,
      title: loc.t('mods.resolve.step1_title'),
      children: [
        // Dropping `_modId` mounts a fresh [IdentitySearchPanel], which runs the seeded search on the way in,
        // as opening on an untracked mod does:
        // an empty box with the folder name typed in reads as a control that did nothing.
        ResolvePageLink(
          modId: modId,
          onSearchInstead: locked
              ? null
              : () => setState(() {
                    _modId = null;
                    _picked = null;
                    _record = null;
                    _recordError = null;
                    _loadingRecord = false;
                    _selectedFile = null;
                    _dontKnow = false;
                  }),
        ),
        if (_recordError != null) ...[
          resolveNotice(context, loc.t('mods.resolve.load_failed'), Icons.cloud_off),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(
              style: smallButtonStyle(context),
              onPressed: locked ? null : () => _loadRecord(modId),
              child: Text(loc.t('mods.resolve.retry')),
            ),
          ),
        ] else
          ResolveFoundCard(
            characterId: widget.mod.characterId,
            name: record?.name ?? _picked?.name ?? _origin?.base?.name ?? '#$modId',
            line: _loadingRecord || record == null ? null : resolveFoundLine(loc, record, result: _picked),
          ),
      ],
    );
  }

  /// Step 2: the file list and its note, or with "I don't know which file" as the answer, the dated card that says what it records.
  /// The link that gives that answer sits at the right of the step's heading, and is disabled with its reason when no date can be worked out, since `assumed_latest` without one compares against nothing.
  Widget _fileStep() {
    final fresh = _freshBaseline;
    final date = _dontKnow ? _datedDate : null;
    final onRecord = _dontKnowOnRecord;
    final locked = _saving || _oneModAfterAll;
    return ResolveStep(
      number: 2,
      done: _dontKnow || _selectedFile != null,
      title: loc.t('mods.resolve.step2_title'),
      action: _dontKnow
          ? null
          : ResolveLink(
              icon: Icons.calendar_today_outlined,
              label: loc.t('mods.resolve.dont_know'),
              tooltip: fresh == null ? loc.t('mods.resolve.dont_know_unavailable') : null,
              onPressed: locked || fresh == null ? null : _chooseDontKnow,
            ),
      children: [
        if (date != null)
          ResolveDatedCard(
            date: date,
            title: loc.t(onRecord ? 'mods.resolve.dated_since_title' : 'mods.resolve.dated_as_of_title',
                params: {'date': formatResolveDate(date)}),
            body: loc.t(onRecord ? 'mods.resolve.dated_since_body' : 'mods.resolve.dated_as_of_body'),
            onPickFile: locked ? null : _pickFileInstead,
          )
        else ...[
          FileChoicePanel(
            resolution: _resolution,
            groupLabel: loc.t('mods.resolve.step2_title'),
            recordedFileId: _modId == _origin?.base?.modId ? _summary.fileId : null,
            // This step answers for the base, so a file a patch on it records is already in the folder:
            // the patch's own page is offered, its file is not.
            heldFileIds: _heldFileIds,
            selectedFileId: _selectedFile?.idRow,
            onSelected: locked
                ? null
                : (file, isExact) => setState(() {
                      _selectedFile = file;
                      _selectionIsExact = isExact;
                      _dontKnow = false;
                    }),
          ),
          Text(loc.t('mods.resolve.step2_note'), style: _note),
        ],
      ],
    );
  }

  TextStyle? get _note => Theme.of(context).textTheme.bodySmall?.copyWith(color: ZenithPalette.of(context).text3);

  /// Step 3, the patches on top in the order they go on, and in a folder recorded as a patch with nothing named under it, the card that names the mod it patches.
  ///
  /// A patch whose files Zenith knows has no ×:
  /// forgetting that record while the files stay is worse than doing nothing,
  /// since the record is what makes the next base update set the patch aside.
  /// A patch with no list of its files is only a record, and its × takes it off the record when Save is pressed.
  ///
  /// A patch with nothing named under it is listed too, without a × or a handle, as it is the folder's only layer.
  /// Nothing can be added over it until its base is named: in the record the bottom layer is the base,
  /// so a layer added on top would make the stack read the patch as the base.
  /// With a base named, the folder's own patch has no × either: taking it off would leave the base alone,
  /// and "This is just one mod after all" is the answer that undoes the naming.
  Widget _patchStep() {
    final pages = ref.watch(knownModPagesProvider);
    final needsBase = _needsBase;
    final rows = [
      if ((needsBase ? _origin?.base : null) case final own?) (download: own, index: 0, staged: null),
      ..._patches,
    ];
    return ResolveStep(
      number: 3,
      title: loc.t('mods.resolve.step3_title'),
      trailing: loc.t('mods.resolve.step3_optional'),
      children: [
        Text(loc.t('mods.resolve.step3_intro'), style: _note?.copyWith(color: ZenithPalette.of(context).text2)),
        if (needsBase) ...[
          ResolveOpenCard(
            icon: Icons.call_split_rounded,
            label: loc.t('mods.resolve.companion_row_unnamed'),
            onTap: _saving || _namingWaitsForFile ? null : _nameTheBase,
          ),
          if (_namingWaitsForFile) Text(loc.t('mods.resolve.step3_name_base_wait'), style: _note),
        ],
        if (rows.isNotEmpty) ...[
          if (!needsBase)
            Text(loc.t('mods.resolve.step3_order'), style: _note?.copyWith(color: ZenithPalette.of(context).text2)),
          PatchOrderList(
            label: loc.t('mods.resolve.step3_list'),
            ids: [for (final row in rows) row.index ?? row.staged!],
            fixed: needsBase || _firstStaysFirst ? 1 : 0,
            enabled: !_saving,
            gripLabel: (i) => loc.t('mods.resolve.step3_grip', params: {
              'name': downloadName(loc, rows[i].download, folderName: widget.mod.name, fetched: pages[rows[i].download.modId]?.name),
            }),
            onMove: (from, to) => _movePatch(from, to, pages),
            itemBuilder: (context, i, place, grip, lifted) =>
                _patchRow(rows[i], pages, position: place + 1, grip: grip, lifted: lifted),
          ),
          // A refusal takes the swap line's place until the next move.
          if (_orderNote ?? _swapLine(pages) case final line?)
            Text(line, style: _note?.copyWith(color: ZenithPalette.of(context).text2)),
        ],
        if (_baseUnderPatch) _oneModAfterAllControl(pages),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            style: smallButtonStyle(context),
            onPressed: _saving || needsBase ? null : _addPatch,
            icon: const Icon(Icons.add_rounded, size: 16),
            label: Text(loc.t('mods.resolve.step3_add')),
          ),
        ),
        if (needsBase) Text(loc.t('mods.resolve.step3_name_base_first'), style: _note),
        Text(loc.t('mods.resolve.step3_note'), style: _note),
        if (_updateFlattensPatches) Text(loc.t('mods.resolve.step3_flatten'), style: _note),
      ],
    );
  }

  Widget _patchRow(_PatchEntry patch, Map<int, GbMod> pages, {required int position, Widget? grip, bool lifted = false}) {
    final download = patch.download;
    final (:page, :file) = downloadRecord(download, pages);
    final staged = patch.staged;
    final shownFile = staged?.file ?? file;
    // The note says why a recorded patch has no ×, or that a patch copied in by hand moves no file.
    // The folder's own layer has neither, under a base named or not.
    final byHand = loc.t('mods.resolve.step3_by_hand');
    final (String? note, bool removable) = staged != null
        ? (byHand, true)
        : patch.index == 0
            ? (null, false)
            : removablePatches(_origin).contains(download)
                ? (loc.t('mods.resolve.step3_installed'), false)
                : _holdsOlderFileList(patch)
                    ? (loc.t('mods.resolve.step3_older_list'), false)
                    : _baseUnderPatch && patch.index == 1
                        ? (null, false)
                        : (byHand, true);
    return ResolvePatchRow(
      characterId: widget.mod.characterId,
      download: download,
      folderName: widget.mod.name,
      page: page,
      position: position,
      grip: grip,
      lifted: lifted,
      file: shownFile == null ? null : fileDisplayName(shownFile),
      date: shownFile?.dateAdded,
      author: staged?.author ?? switch (page?.submitter?.name) {
        final by? when by.trim().isNotEmpty => by,
        _ => null,
      },
      note: note,
      onRemove: removable && !_saving ? () => _removePatch(patch) : null,
    );
  }

  /// "This is just one mod after all" in a patch-shaped folder with a base named:
  /// a quiet button that stages taking the base off, and once staged, what Save will do with a button that takes it back.
  Widget _oneModAfterAllControl(Map<int, GbMod> pages) {
    if (!_oneModAfterAll) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(
          style: smallButtonStyle(context),
          onPressed: _saving ? null : _stageOneModAfterAll,
          child: Text(loc.t('mods.resolve.companion_remove')),
        ),
      );
    }
    final base = _origin!.base!;
    final name = downloadName(loc, base, folderName: widget.mod.name, fetched: pages[base.modId]?.name ?? _pageName(base.modId ?? -1));
    return Row(
      spacing: 12,
      children: [
        Expanded(child: Text(loc.t('mods.resolve.step3_one_mod_staged', params: {'mod': name}), style: _note)),
        TextButton(
          style: smallButtonStyle(context),
          onPressed: _saving ? null : () => setState(() => _oneModAfterAll = false),
          child: Text(loc.t('mods.resolve.step3_one_mod_keep')),
        ),
      ],
    );
  }
}

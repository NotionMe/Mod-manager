import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/gamebanana/gamebanana.dart';
import '../../models/mod_download.dart';
import '../../models/origin_enums.dart';
import '../../services/origin_resolution.dart';
import '../../services/update_check_run.dart';
import '../../utils/state_providers.dart';
import '../../utils/zzz_characters.dart';
import '../components/question_parts.dart' show ChoiceRowFrame, ChoiceRowLook;
import '../components/resolve/file_choice_panel.dart';
import '../components/resolve/identity_search_panel.dart';
import '../components/resolve/resolve_fragments.dart';
import '../components/zenith_controls.dart';
import '../components/zenith_dialog.dart';
import 'resolve_origin_view.dart';

/// The answer this step returns: a companion to record, or an instruction to
/// remove the one already there.
///
/// A sealed pair rather than a nullable `ModCompanion`, because "cancel" and
/// "there is no other mod after all" are different answers and only the second
/// may write.
sealed class CompanionOutcome {
  const CompanionOutcome();
}

class CompanionNamed extends CompanionOutcome {
  const CompanionNamed(this.companion, {this.modName, this.file, this.author});

  final ModDownload companion;

  /// The mod page's own name, when this step had the record in hand.
  ///
  /// Carried so a caller can say *which* mod was recorded rather than printing
  /// an id. The companion carries it too, as its display copy (`ModDownload.name`).
  final String? modName;

  /// The file row the user picked, when they picked one.
  ///
  /// The companion carries its id, which is enough to *describe* it and not
  /// enough to fetch it — a download needs the row itself. Carried so a caller
  /// that is about to install this mod does not have to re-fetch the record to
  /// find the file the user was just looking at.
  ///
  /// **Null means they answered "I don't know which file"**, and that is the
  /// answer: there is nothing to install, only something to record.
  final GbFile? file;

  /// The page's submitter, when the page was picked from a search result, which carries one.
  final String? author;
}

class CompanionRemoved extends CompanionOutcome {
  const CompanionRemoved();
}

/// Where the named download goes in the folder's stack.
enum CompanionPlacement {
  /// Under everything: the mod a patch-shaped folder patches. It may be undone ("one mod after all").
  underneath,

  /// On top: a patch copied into the folder by hand. A file or "I don't know which file" must be answered.
  onTop,
}

/// Names **another download in this folder**, and which file of it.
///
/// A pushed step rather than a section of the tracking dialog:
/// that dialog's two escape hatches must stay one click from the bottom,
/// and a second search and file list inline is what pushes them off it.
///
/// What it may claim is narrower than what the primary step may:
///
/// - **Nothing here ever reaches `exact`.** We did not download these bytes;
///   the user is telling us what they put in the folder. `user` is the honest
///   ceiling, and the one path that beats it is an install that writes the
///   files itself.
/// - **A file already in the folder is refused** ([heldFileIds]), never a page,
///   except [refusedPageIds]: on top, a page already recorded as a patch,
///   since one page has at most one patch in a folder.
Future<CompanionOutcome?> showCompanionResolveDialog(
  BuildContext context, {
  required String modName,
  Set<int> heldFileIds = const <int>{},
  ModDownload? existing,
  CompanionPlacement placement = CompanionPlacement.underneath,
  Set<int> refusedPageIds = const <int>{},
  String characterId = unknownCharacterId,
}) {
  return showDialog<CompanionOutcome>(
    context: context,
    builder: (_) => CompanionResolveDialog(
      modName: modName,
      heldFileIds: heldFileIds,
      existing: existing,
      placement: placement,
      refusedPageIds: refusedPageIds,
      characterId: characterId,
    ),
  );
}

class CompanionResolveDialog extends ConsumerStatefulWidget {
  const CompanionResolveDialog({
    super.key,
    required this.modName,
    this.heldFileIds = const <int>{},
    this.existing,
    this.placement = CompanionPlacement.underneath,
    this.refusedPageIds = const <int>{},
    this.characterId = unknownCharacterId,
  });

  /// The folder's name — what the search is seeded with. A patch folder is
  /// usually named after the patch, which is a decent search for the mod it
  /// patches, and the user edits it either way.
  final String modName;

  /// The files the folder's other layers record, greyed in the file picker
  /// with "Already in this folder" under them. Not the base on file's own: it
  /// is the layer the answer replaces.
  final Set<int> heldFileIds;

  /// **No role is asked for and none is stored here.**
  /// The [placement] says where the answer goes, and the write that puts it there takes the role from that position.
  final ModDownload? existing;

  final CompanionPlacement placement;

  /// Pages that cannot be named, greyed in the search with "Already added".
  final Set<int> refusedPageIds;

  /// The folder's character, whose ground the page's tile is drawn on.
  final String characterId;

  @override
  ConsumerState<CompanionResolveDialog> createState() =>
      _CompanionResolveDialogState();
}

class _CompanionResolveDialogState
    extends ConsumerState<CompanionResolveDialog> {
  int? _modId;
  GbMod? _record;

  /// The search result the page was picked from, which carries the submitter the record lacks.
  GbMod? _picked;
  Object? _recordError;
  bool _loading = false;

  GbFile? _selectedFile;

  /// "I don't know which file" — the **answer**, not the date it resolves to.
  ///
  /// The date is read from the record at write time rather than stored,
  /// because a stored one outlives the identity it came from: answered for one
  /// mod and then changed to another, it records the first mod's creation date
  /// as the second's baseline. A baseline later than the mod it describes hides
  /// every file published before it, silently.
  bool _assumeLatest = false;

  bool get _onTop => widget.placement == CompanionPlacement.onTop;

  @override
  void initState() {
    super.initState();
    _modId = widget.existing?.modId;
    if (_modId case final id?) _loadRecord(id);
  }

  AppLocalizations get loc => context.loc;

  Future<void> _loadRecord(int modId) async {
    setState(() {
      _loading = true;
      _recordError = null;
      _record = null;
      // A new identity has not been answered for yet — neither answer carries
      // across, because both are about the mod that was picked before it.
      _selectedFile = null;
      _assumeLatest = false;
    });
    try {
      final record =
          await fetchModRecord(ref.read(gameBananaClientProvider), modId);
      if (!mounted) return;
      // So the mod this names can show its file and author once installed.
      keepModPages(ref, {modId: record});
      // A page picked since is the one on screen: this page's files must not be listed under it.
      if (_modId != modId) return;
      setState(() {
        _record = record;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || _modId != modId) return;
      setState(() {
        _recordError = e;
        _loading = false;
      });
    }
  }

  void _searchInstead() => setState(() {
        _modId = null;
        _record = null;
        _picked = null;
        _recordError = null;
        _loading = false;
        _selectedFile = null;
        _assumeLatest = false;
      });

  FileResolution get _resolution {
    final record = _record;
    if (record == null) return FileResolution.empty;
    return rankResolveCandidates(
      files: record.allFiles,
      // All three signals describe the download this folder was installed
      // from, not the one being named here. The folder name is the *patch's*,
      // so ranking the base mod's files by it can only mislead.
      folderName: '',
      installedAt: null,
      archiveMd5: null,
    );
  }

  /// On top, a layer must name its file or say it does not know:
  /// a page with no file and no date reads "Which file?" with nothing that ever asks again.
  bool get _canAdd {
    if (_modId == null || _loading) return false;
    if (!_onTop) return true;
    return _record != null && (_selectedFile != null || _assumeLatest);
  }

  void _add() {
    final modId = _modId;
    if (modId == null) return;
    final file = _selectedFile;
    // Read here rather than when the tile was tapped, so it can only ever be
    // the date of the mod being written.
    final baseline =
        file == null && _assumeLatest ? _record?.dateAdded : null;
    final author = _picked?.submitter?.name;
    Navigator.of(context).pop(
      CompanionNamed(
        ModDownload(
          // No role: the write that puts this layer in place sets the role from the position.
          modId: modId,
          // `user`, never `exact` — see the class doc.
          modIdConfidence: OriginConfidence.user,
          name: _record?.name,
          versionConfidence: baseline != null ? OriginConfidence.assumedLatest : OriginConfidence.unknown,
          baselineRemoteDate: baseline,
        ).withFile(file, confidence: OriginConfidence.user),
        modName: _record?.name,
        file: file,
        author: author == null || author.trim().isEmpty ? null : author,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return ZenithDialog.sectioned(
      width: 640,
      maxHeight: 760,
      headerDivider: true,
      title: loc.t(_onTop ? 'mods.resolve.patch_title' : 'mods.resolve.companion_title'),
      subtitle: widget.modName,
      bodyPadding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      onSubmit: _canAdd ? _add : null,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(loc.t('mods.resolve.cancel')),
        ),
        FilledButton(
          onPressed: _canAdd ? _add : null,
          child: Text(loc.t('mods.resolve.companion_add')),
        ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          Text(
            loc.t(_onTop ? 'mods.resolve.patch_heading' : 'mods.resolve.companion_heading'),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text),
          ),
          if (_modId == null)
            IdentitySearchPanel(
              seed: widget.modName,
              refusedIds: widget.refusedPageIds,
              onPicked: (id, result) {
                setState(() {
                  _modId = id;
                  _picked = result;
                });
                _loadRecord(id);
              },
            )
          else
            ..._bound(),
          if (!_onTop && widget.existing != null)
            ResolveHatch(
              icon: Icons.link_off_rounded,
              label: loc.t('mods.resolve.companion_remove'),
              hint: loc.t('mods.resolve.companion_remove_hint'),
              onPressed: () => Navigator.of(context).pop(const CompanionRemoved()),
            ),
        ],
      ),
    );
  }

  List<Widget> _bound() {
    final modId = _modId!;
    final record = _record;
    return [
      ResolvePageLink(modId: modId, onSearchInstead: _searchInstead),
      if (_recordError != null) ...[
        resolveNotice(context, loc.t('mods.resolve.load_failed'), Icons.cloud_off),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            style: smallButtonStyle(context),
            onPressed: () => _loadRecord(modId),
            child: Text(loc.t('mods.resolve.retry')),
          ),
        ),
      ] else ...[
        ResolveFoundCard(
          characterId: widget.characterId,
          name: record?.name ?? _picked?.name ?? '#$modId',
          line: record == null
              ? null
              : resolveFoundLine(loc, record, result: _picked),
        ),
        if (record != null) ...[
          // Nothing records which variant is in the folder,
          // and rows with no reasons on them would imply the app simply failed to rank rather than that it cannot.
          resolveNotice(context, loc.t('mods.resolve.companion_file_unknown'), Icons.help_outline),
          FileChoicePanel(
            resolution: _resolution,
            heading: loc.t('mods.resolve.file_heading'),
            groupLabel: loc.t('mods.resolve.file_heading'),
            recordedFileId: widget.existing?.fileId,
            heldFileIds: widget.heldFileIds,
            selectedFileId: _selectedFile?.idRow,
            // `isExact` is discarded: a banked-hash match is a fact about the archive *this folder's primary* was
            // extracted from, and it says nothing about a download somebody dragged in beside it.
            onSelected: (file, _) => setState(() {
              _selectedFile = file;
              _assumeLatest = false;
            }),
            extraChoice: _dontKnowRow(),
          ),
        ],
      ],
    ];
  }

  /// The same "I don't know which file" answer the primary step offers, applied to this identity,
  /// as one more choice beside the files.
  /// Its baseline is the other mod's own creation date rather than an install date:
  /// the folder has one install date and it belongs to the download we performed, not to this one.
  Widget _dontKnowRow() {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final baseline = _record?.dateAdded;
    return ChoiceRowFrame(
      look: ChoiceRowLook.field,
      selected: _selectedFile == null && _assumeLatest,
      onTap: baseline == null
          ? null
          : () => setState(() {
                _selectedFile = null;
                _assumeLatest = true;
              }),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(loc.t('mods.resolve.dont_know'), style: text.bodyMedium?.copyWith(color: palette.text)),
          Text(
            baseline == null
                ? loc.t('mods.resolve.dont_know_unavailable')
                : loc.t('mods.resolve.dont_know_hint', params: {'date': formatResolveDate(baseline)}),
            style: text.bodySmall?.copyWith(color: palette.text3),
          ),
        ],
      ),
    );
  }
}

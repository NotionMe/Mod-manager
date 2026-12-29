/// Naming the mod a patch patches, and which of its files (`docs/origin-tracking.md` §10): a GameBanana search or a
/// pasted mod link, the mods the patch's page links listed first, and the picked mod's files in a menu.
///
/// Nothing is picked for the user. The one exception is the tracking dialog's rule for a page with one file: that file
/// is picked once its mod is.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/gamebanana/gamebanana.dart';
import '../../services/addons/addon_catalog.dart';
import '../../services/gamebanana/content_filter.dart';
import '../../services/gamebanana/file_selection.dart';
import '../../services/gamebanana/gamebanana_client.dart';
import '../../services/log/logger.dart';
import '../../services/update_check_run.dart';
import '../../utils/state_providers.dart';
import 'marketplace/gb_thumbnail.dart';
import 'question_parts.dart';
import 'resolve/identity_search_panel.dart';
import 'resolve/resolve_fragments.dart';
import 'zenith_controls.dart' show smallButtonStyle;
import 'zenith_menu.dart';

final _log = Logger('install');

/// What a base picker came to: the mod's page id, its record once read, and the file picked.
class BasePick {
  const BasePick({required this.modId, this.page, this.file});

  final int modId;
  final GbMod? page;
  final GbFile? file;
}

/// One picker's search, suggestions and pick, kept by the window so a card closed and opened again shows them as they
/// were.
///
/// [suggested] are the mods the patch's page links, listed first and picked by nobody. [heldFileIds] are files the
/// folder already holds, greyed in the file menu.
class BaseChoice extends ChangeNotifier {
  BaseChoice({List<int> suggested = const <int>[], this.heldFileIds = const <int>{}}) : _suggested = [...suggested];

  final List<int> _suggested;
  final Set<int> heldFileIds;

  /// The l10n key of why [file] of the picked mod can't be the base, or null when it can.
  ///
  /// An addon's own file never can: the base is copied into the patch's folder, which would make a second one of it
  /// beside the addon.
  String? refusalOf(GbFile file) {
    if (heldFileIds.contains(file.idRow)) return 'mods.resolve.file_in_folder';
    final addon = addonOfPage(_modId);
    return addon != null && isAddonFile(addon, name: file.file, description: file.description)
        ? 'mods.base_picker.file_addon'
        : null;
  }

  List<int> get suggested => _suggested;

  /// What the search box holds.
  final TextEditingController query = TextEditingController();

  List<GbMod>? _results;
  bool _searching = false;
  Object? _searchError;
  bool _fileLink = false;
  int _searchAsked = 0;

  final Map<int, GbMod> _suggestedPages = {};
  bool _suggestionsAsked = false;

  int? _modId;
  GbMod? _listed;
  GbMod? _record;
  bool _loading = false;
  Object? _recordError;
  GbFile? _file;
  bool _disposed = false;

  List<GbMod>? get results => _results;
  bool get searching => _searching;
  Object? get searchError => _searchError;

  /// The box held a `/dl/` file link, which can't name a mod.
  bool get fileLink => _fileLink;

  /// The linked mods' pages, by id, as they come in.
  Map<int, GbMod> get suggestedPages => _suggestedPages;

  int? get modId => _modId;

  /// The search result or linked page the mod was picked from; null for a pasted link.
  GbMod? get listed => _listed;

  /// The picked mod's record with its files, once read.
  GbMod? get record => _record;
  bool get loading => _loading;
  Object? get recordError => _recordError;
  GbFile? get file => _file;

  /// The picked mod's name, as far as it is known.
  String? get modName => _record?.name ?? _listed?.name;

  /// A mod and one of its files are picked.
  bool get ready => _modId != null && _file != null;

  BasePick? get value => switch (_modId) { final id? => BasePick(modId: id, page: _record, file: _file), null => null };

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Runs what the box holds: a pasted mod link picks that mod, a file link says it can't name one, and words search.
  Future<void> search(GameBananaClient client) async {
    final text = query.text.trim();
    final asked = ++_searchAsked;
    _fileLink = false;
    _searchError = null;
    // A search still running is dropped by [asked], so its end will not clear this.
    _searching = false;
    final pasted = readModSearch(text);
    if (pasted.modId case final id?) {
      _changed();
      return pick(client, id, null);
    }
    if (pasted.fileLink) {
      _fileLink = true;
      _results = const <GbMod>[];
      _changed();
      return;
    }
    if (text.isEmpty) {
      _results = null;
      _changed();
      return;
    }
    _searching = true;
    _changed();
    try {
      final page = await client.searchMods(text);
      if (asked != _searchAsked) return;
      _results = page.records;
    } catch (e) {
      if (asked != _searchAsked) return;
      _searchError = e;
    }
    _searching = false;
    _changed();
  }

  /// Reads the linked mods' pages for their rows, once.
  Future<void> loadSuggestions(GameBananaClient client) async {
    if (_suggestionsAsked) return;
    _suggestionsAsked = true;
    await _readPages(client, [..._suggested]);
  }

  /// Lists [ids] as linked mods too, each once, and reads their pages: for links found after the picker opened.
  Future<void> suggest(GameBananaClient client, Iterable<int> ids) async {
    final added = [for (final id in ids.toSet()) if (!_suggested.contains(id)) id];
    if (added.isEmpty || _disposed) return;
    _suggested.addAll(added);
    _changed();
    await _readPages(client, added);
  }

  Future<void> _readPages(GameBananaClient client, List<int> ids) async {
    for (final id in ids) {
      if (_disposed) return;
      try {
        _suggestedPages[id] = await client.modProfile(id);
      } catch (e) {
        // The row stays, named by its id: the link is still the author's.
        _log.warning('could not read a linked mod for the base picker', error: e, fields: {'mod_id': id});
      }
      _changed();
    }
  }

  /// Picks the mod [modId], [listed] the row it was picked from, and reads its files. A page with one file has it
  /// picked, unless it can't be the base ([refusalOf]).
  Future<void> pick(GameBananaClient client, int modId, GbMod? listed) {
    if (_modId == modId && (_loading || _record != null)) return Future.value();
    _modId = modId;
    _listed = listed ?? _suggestedPages[modId] ?? _listedIn(_results, modId);
    _file = null;
    return _read(client, modId);
  }

  /// The user's earlier answer, for a question asked again: the mod [modId], called [name], and its [file]. Its files
  /// are read when the picker shows it.
  void restore({required int modId, String? name, required GbFile file}) {
    _modId = modId;
    _listed = GbMod(idRow: modId, name: name);
    _file = file;
    _changed();
  }

  Future<void> _read(GameBananaClient client, int modId) async {
    _record = null;
    _recordError = null;
    _loading = true;
    _changed();
    try {
      final record = await fetchModRecord(client, modId);
      // A mod picked since is the one shown, so this one's files must not be listed under it.
      if (_modId != modId) return;
      _record = record;
      final files = record.allFiles ?? const <GbFile>[];
      if (_file == null && files.length == 1 && refusalOf(files.single) == null) _file = files.single;
    } catch (e) {
      if (_modId != modId) return;
      _recordError = e;
    }
    _loading = false;
    _changed();
  }

  /// Reads the picked mod's files when they have not been, or again after a failure, keeping the file picked.
  Future<void> retry(GameBananaClient client) async {
    final id = _modId;
    if (id != null && !_loading) await _read(client, id);
  }

  void pickFile(GbFile file) {
    if (refusalOf(file) != null) return;
    _file = file;
    _changed();
  }

  static GbMod? _listedIn(List<GbMod>? mods, int id) {
    for (final mod in mods ?? const <GbMod>[]) {
      if (mod.idRow == id) return mod;
    }
    return null;
  }

  @override
  void dispose() {
    _disposed = true;
    query.dispose();
    super.dispose();
  }
}

/// The picker over [choice]. [linkedFrom] names the page the linked mods come from; null says the patch's page.
class BasePicker extends ConsumerStatefulWidget {
  const BasePicker({super.key, required this.choice, this.linkedFrom});

  final BaseChoice choice;
  final String? linkedFrom;

  @override
  ConsumerState<BasePicker> createState() => _BasePickerState();
}

class _BasePickerState extends ConsumerState<BasePicker> {
  BaseChoice get _choice => widget.choice;

  GameBananaClient get _client => ref.read(gameBananaClientProvider);

  @override
  void initState() {
    super.initState();
    _choice.loadSuggestions(_client);
    // An earlier answer restored, whose files the menu still needs. After the first frame: the read says it is
    // loading at once, and the window listening rebuilds, which it can't while it is building this.
    if (_choice.modId != null && _choice.record == null && _choice.recordError == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _choice.retry(_client);
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: _choice, builder: (context, _) => _picker(context));

  Widget _picker(BuildContext context) {
    final loc = context.loc;
    final choice = _choice;
    final rows = _rows();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        QuestionSearchField(
          hint: loc.t('mods.resolve.search_hint'),
          controller: choice.query,
          onSubmitted: (_) => choice.search(_client),
        ),
        if (choice.fileLink)
          resolveNotice(context, loc.t('mods.resolve.paste_is_file_link'), Icons.link_off)
        else if (choice.searching)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Center(child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.2))),
          )
        else if (choice.searchError != null)
          resolveNotice(context, loc.t('mods.resolve.load_failed'), Icons.cloud_off)
        else if (choice.results?.isEmpty ?? false)
          resolveNotice(context, loc.t('mods.resolve.no_results'), Icons.search_off),
        if (rows.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260),
            child: SingleChildScrollView(
              child: ChoiceGroup(
                label: loc.t('mods.patch_modal.new_mod'),
                children: [for (final row in rows) _row(context, row.id, row.page, linked: row.linked)],
              ),
            ),
          ),
      ],
    );
  }

  /// The picked mod when no other row is it, then the linked mods, then the search's results, each mod once.
  List<({int id, GbMod? page, bool linked})> _rows() {
    final choice = _choice;
    final seen = <int>{};
    final rows = <({int id, GbMod? page, bool linked})>[];
    final linked = choice.suggested.toSet();
    final results = choice.results ?? const <GbMod>[];
    final picked = choice.modId;
    if (picked != null && !linked.contains(picked) && !results.any((mod) => mod.idRow == picked)) {
      rows.add((id: picked, page: choice.listed, linked: false));
      seen.add(picked);
    }
    for (final id in choice.suggested) {
      if (seen.add(id)) rows.add((id: id, page: choice.suggestedPages[id], linked: true));
    }
    for (final mod in results) {
      if (seen.add(mod.idRow)) rows.add((id: mod.idRow, page: mod, linked: false));
    }
    return rows;
  }

  Widget _row(BuildContext context, int id, GbMod? page, {required bool linked}) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final choice = _choice;
    final selected = choice.modId == id;
    final name = (selected ? choice.modName : null) ?? page?.name ?? '#$id';
    final detail = [
      if (page?.submitter?.name case final by? when by.isNotEmpty) loc.t('marketplace.by_author', params: {'author': by}),
      // A listing names the character in its sub-category, a profile in its category.
      ?(page?.subCategory ?? page?.category)?.name,
    ].join(' · ');
    final hint = linked
        ? loc.t(widget.linkedFrom == null ? 'mods.base_picker.linked_patch' : 'mods.base_picker.linked',
            params: {'mod': widget.linkedFrom ?? ''})
        : null;
    final treatment = page == null ? ContentTreatment.show : searchTreatment(page, ref.watch(contentFilterProvider));
    return ChoiceRowFrame(
      selected: selected,
      onTap: () => choice.pick(_client, id, page),
      semanticsLabel: [name, if (detail.isNotEmpty) detail, ?hint].join(', '),
      trailing: [if (selected) _fileSelect(context)],
      child: Row(
        spacing: 12,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: GbThumbnail(
              image: page == null || page.images.isEmpty ? null : page.images.first,
              treatment: treatment,
              width: 40,
              height: 28,
              minWidth: 100,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text),
                    ),
                    if (hint != null) DashedHint(hint),
                  ],
                ),
                if (selected && choice.recordError != null)
                  Text(loc.t('mods.resolve.load_failed'), style: text.bodySmall?.copyWith(color: palette.text3))
                else if (detail.isNotEmpty)
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(color: palette.text3),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The picked mod's file, a select that opens its files (the board's `.sel`); a spinner while they are read, and
  /// Retry when they could not be.
  Widget _fileSelect(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final choice = _choice;
    if (choice.loading) {
      return const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (choice.recordError != null) {
      return OutlinedButton(
        style: smallButtonStyle(context),
        onPressed: () => choice.retry(_client),
        child: Text(loc.t('mods.resolve.retry')),
      );
    }
    final file = choice.file;
    final label = file == null ? loc.t('mods.base_picker.file_pick') : fileDisplayName(file);
    return Builder(
      builder: (context) => Semantics(
        button: true,
        label: label,
        child: Material(
          color: palette.chip,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: palette.fieldBorder),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('base-file-select'),
            hoverColor: palette.rowHover,
            onTap: () => _openFiles(context),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 32, maxWidth: 240),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 10,
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(color: file == null ? palette.text2 : palette.text),
                      ),
                    ),
                    Icon(Icons.expand_more_rounded, size: 14, color: palette.text3),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openFiles(BuildContext anchorContext) async {
    final choice = _choice;
    final record = choice.record;
    if (record == null) return;
    final box = anchorContext.findRenderObject()! as RenderBox;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    final files = record.allFiles ?? const <GbFile>[];
    final picked = await showZenithPopover<GbFile>(
      anchorContext,
      target: anchor,
      builder: (context) => _FileMenu(
        title: context.loc.t('mods.base_picker.file_label', params: {'mod': choice.modName ?? '#${choice.modId}'}),
        current: [for (final file in files) if (!file.isArchived) file],
        archived: [for (final file in files) if (file.isArchived) file],
        refusalOf: choice.refusalOf,
        picked: choice.file?.idRow,
      ),
    );
    if (picked != null) choice.pickFile(picked);
  }
}

/// The picked mod's files: the current ones, then the archived ones after a line, each its name over what the author
/// says about it. A file that can't be the base is greyed, with the reason ([BaseChoice.refusalOf]).
class _FileMenu extends StatelessWidget {
  const _FileMenu({
    required this.title,
    required this.current,
    required this.archived,
    required this.refusalOf,
    required this.picked,
  });

  final String title;
  final List<GbFile> current;
  final List<GbFile> archived;
  final String? Function(GbFile file) refusalOf;
  final int? picked;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final first = [...current, ...archived].where((file) => refusalOf(file) == null).firstOrNull;
    return ZenithMenuSurface(
      width: 340,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 380),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelMedium?.copyWith(color: palette.text, fontWeight: FontWeight.w600),
                ),
              ),
              for (final file in current) _entry(context, file, autofocus: file == first),
              if (current.isNotEmpty && archived.isNotEmpty)
                Container(height: 1, margin: const EdgeInsets.symmetric(vertical: 5, horizontal: 4), color: palette.line),
              for (final file in archived) _entry(context, file, autofocus: file == first),
            ],
          ),
        ),
      ),
    );
  }

  Widget _entry(BuildContext context, GbFile file, {required bool autofocus}) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final refusal = refusalOf(file);
    final refused = refusal != null;
    final detail = refused ? loc.t(refusal) : fileDisplayDetail(file);
    final name = fileDisplayName(file);
    return Semantics(
      button: true,
      enabled: !refused,
      selected: file.idRow == picked,
      label: [name, ?detail].join(', '),
      excludeSemantics: true,
      child: Opacity(
        opacity: refused ? .5 : 1,
        child: InkWell(
          autofocus: autofocus,
          borderRadius: BorderRadius.circular(7),
          hoverColor: palette.hover,
          focusColor: palette.hover,
          onTap: refused ? null : () => Navigator.of(context).pop(file),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              spacing: 10,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyMedium?.copyWith(color: palette.text)),
                      if (detail != null)
                        Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodySmall?.copyWith(color: palette.text3)),
                    ],
                  ),
                ),
                if (file.idRow == picked) Icon(Icons.check_rounded, size: 16, color: palette.accent),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

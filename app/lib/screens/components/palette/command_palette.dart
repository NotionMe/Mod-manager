import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/palette.dart';
import '../../../core/type_scale.dart';
import '../../../l10n/app_localizations.dart';
import '../../../models/character_info.dart';
import '../../../models/addon.dart';
import '../../../services/addons/addon_catalog.dart';
import '../../../services/palette_search.dart';
import '../../../utils/addon_providers.dart';
import '../../../utils/categories.dart';
import '../../../utils/member_names.dart';
import '../../../utils/mod_tags.dart';
import '../../../utils/notifications.dart';
import '../../../utils/state_providers.dart';
import '../../../utils/zzz_characters.dart';
import '../../addons/addon_press.dart';
import '../../shell/app_sidebar.dart' show destinationIcon;
import '../../shell/keycap.dart';
import '../mod_switch_press.dart';
import 'command_palette_route.dart';
import 'palette_actions.dart';
import 'palette_rows.dart';

/// The command palette's field, list and footer (`docs/command-palette.md`). Closes its route with what Enter picked;
/// the host runs it. Space on a mod's or an addon's row reached with an arrow key is the one thing done with the palette open.
///
/// The order of the rows is worked out when the query changes and when the library's mods, their names, characters,
/// members or tags change, never when a mod is turned on or off: the rows read their badges and counts live, so a
/// toggle never moves a row from under the cursor.
class CommandPalette extends ConsumerStatefulWidget {
  const CommandPalette({super.key});

  @override
  ConsumerState<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends ConsumerState<CommandPalette> {
  final _field = TextEditingController();
  final _scroll = ScrollController();
  String _text = '';

  /// An arrow key took the list in hand; typing gives the field back. Space is a row's switch only while set.
  bool _navigated = false;

  /// What the rows were worked out from, so they are worked out again only when it changes.
  String? _frozenText;
  int? _frozenLibrary;
  PaletteQuery _query = PaletteQuery.parse('');
  PaletteResults _results = const PaletteResults(groups: [], noResults: false, actionsOnly: false);
  List<PaletteEntry> _rows = const [];
  Map<Object, String> _pageLabels = const {};
  Map<PaletteActionKind, String> _globalLabels = const {};
  int _current = 0;
  final _rowKeys = <int, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    _field.addListener(() {
      if (_field.text == _text) return;
      setState(() {
        _text = _field.text;
        _navigated = false;
      });
    });
  }

  @override
  void dispose() {
    _field.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// The rows a press can land on: the results, or the one "Search GameBanana" row when nothing matched.
  int get _rowCount => _results.searchGameBanana ? 1 : _rows.length;

  PaletteEntry? get _currentEntry => _rows.isEmpty ? null : _rows[_current];

  /// What the order depends on: each mod's id, name, character, member and tags, and whether the library was read.
  /// Not whether a mod is on.
  int _librarySignature(List<ModInfo> mods, bool read) => Object.hash(
    read,
    Object.hashAll([
      for (final m in mods) Object.hash(m.id, m.name, m.characterId, m.characterMember, Object.hashAll(m.tags)),
    ]),
  );

  void _refreeze(String text, int library) {
    final loc = context.loc;
    final previous = _currentEntry;
    final mods = ref.read(ordinaryModsProvider);
    final read = ref.read(libraryProvider).hasValue;
    final counts = ref.read(libraryGroupCountsProvider);
    final checks = ref.read(modUpdateChecksProvider);
    var order = 0;
    PaletteCharacter other(String id) {
      final name = libraryGroupName(id, loc);
      final c = counts[id] ?? LibraryGroupCounts.empty;
      return PaletteCharacter(
        groupId: id,
        name: name,
        shortName: name,
        ownTerms: const [],
        memberTerms: const [],
        isAgent: false,
        order: order++,
        mods: c.mods,
        active: c.active,
      );
    }

    // In the character list's order: the categories and Unassigned, then the roster.
    final characters = [
      for (final category in builtInCategories) other(category.id),
      other(unknownCharacterId),
      for (final agent in zzzCharactersData)
        PaletteCharacter.fromCharacter(
          agent,
          order: order++,
          mods: counts[agent.id]?.mods ?? 0,
          active: counts[agent.id]?.active ?? 0,
        ),
    ];
    final paletteMods = [
      for (final mod in mods)
        PaletteMod(
          id: mod.id,
          name: mod.name,
          line: modCharacterName(mod, loc),
          groupId: libraryGroupOf(mod.characterId),
          tags: mod.tags,
          active: mod.isActive,
          hasUpdate: checks[mod.id]?.hasUpdate ?? false,
          favorite: mod.isFavorite,
        ),
    ];
    final pages = _pages(loc);
    final globals = paletteGlobalActions(ProviderScope.containerOf(context, listen: false), loc);

    _query = PaletteQuery.parse(text);
    _results = paletteResults(
      query: _query,
      characters: characters,
      mods: paletteMods,
      addons: [
        for (final MapEntry(key: id, value: spec) in addonCatalog.entries)
          PaletteAddon(
            id: id,
            name: spec.name,
            // Also in English, for a user of another language.
            settings: switch (id) {
              AddonId.rabbitFx => [
                loc.t('addons.set.shader_cache'),
                'Shader cache',
                loc.t('addons.set.remove_censoring'),
                'Remove censoring',
              ],
              AddonId.censorRemover => [loc.t('addons.set.no_outlines'), 'No Outlines'],
              AddonId.hideUid => [
                loc.t('addons.set.hide_corner'),
                'UID in the corner',
                loc.t('addons.set.hide_profile'),
                'UID on your profile',
                loc.t('addons.set.hide_photo'),
                'UID on photos',
                loc.t('addons.set.hide_photo_name'),
                'Name on photos',
                loc.t('addons.set.hide_inter_knot'),
                'UID in the Inter-Knot',
                loc.t('addons.set.hide_network'),
                'Network status bars',
                loc.t('addons.set.hide_after_f6'),
                'Keep hiding after F6',
              ],
              AddonId.agentViewer => [
                loc.t('addons.set.green_screen'),
                'Green screen colour',
                loc.t('addons.set.move_speed'),
                'Movement speed',
                loc.t('addons.set.turn_speed'),
                'Rotation speed',
              ],
              AddonId.universalHideUi => const [],
              AddonId.reShade => notAMod(id),
            },
          ),
      ],
      tags: [for (final t in libraryTagCounts(mods)) PaletteTag(tag: t.tag, count: t.count)],
      pages: pages,
      actions: globals,
      libraryRead: read,
      bulkRunning: ref.read(allModsBulkRunningProvider),
      bulkBlocked: ref.read(allModsBulkRunningProvider) || ref.read(libraryTogglesProvider) > 0,
    );
    _rows = [for (final group in _results.groups) ...group.entries];
    _pageLabels = {for (final page in pages) page.page: page.label};
    _globalLabels = {for (final action in globals) action.kind: action.label};
    // A typed change starts on the first row. A library change under a standing query keeps the current entry when
    // it is still listed; a row the cursor lands on by itself was reached by no arrow key, so Space goes back to the
    // field.
    final kept = previous == null || text != _frozenText ? -1 : _rows.indexOf(previous);
    if (kept < 0) _navigated = false;
    _current = kept >= 0 ? kept : 0;
    _rowKeys.clear();
    _frozenText = text;
    _frozenLibrary = library;
    _revealCurrent();
  }

  /// The sidebar's pages in its order, Downloads included, then each Settings section.
  List<PalettePageItem> _pages(AppLocalizations loc) {
    PalettePageItem page(Object key, String labelKey) => PalettePageItem(page: key, label: loc.t(labelKey));

    return [
      page(AppDestination.characters, 'navigation.characters'),
      page(AppDestination.allMods, 'navigation.all_mods'),
      page(AppDestination.updates, 'navigation.updates'),
      page(AppDestination.loadouts, 'navigation.loadouts'),
      page(AppDestination.addons, 'navigation.addons'),
      page(AppDestination.browse, 'navigation.browse'),
      page(PalettePanel.downloads, 'navigation.downloads'),
      page(AppDestination.settings, 'navigation.settings'),
      // Settings' own sections, in its order and under its own labels.
      for (final section in SettingsSection.values)
        PalettePageItem(
          page: section,
          label: loc.t('palette.settings_section', params: {'section': loc.t('settings.nav.${section.name}')}),
          sectionLabel: loc.t('settings.nav.${section.name}'),
        ),
    ];
  }

  bool get _bulkRunning => ref.read(allModsBulkRunningProvider);

  /// Space is the list's, not the field's: after an arrow key, on the row of a mod or of an addon that is installed.
  bool get _spaceIsTheList =>
      _navigated &&
      switch (_currentEntry) {
        ModEntry() => true,
        AddonEntry(:final id) => ref.read(addonModsProvider).containsKey(id),
        _ => false,
      };

  /// Space turns the mod or the addon on or off: the list's, and not while its switch is greyed out, by a bulk action
  /// for a mod and by a job on it for an addon.
  bool get _spaceActs =>
      _spaceIsTheList &&
      switch (_currentEntry) {
        AddonEntry(:final id) => addonSwitchIsLive(ref.read(addonWorkProvider), id),
        _ => !_bulkRunning,
      };

  void _move(int by) {
    if (_rowCount == 0) return;
    setState(() {
      _current = (_current + by) % _rowCount;
      _navigated = true;
    });
    _revealCurrent();
  }

  /// Scrolls the current row into view once the frame is laid out: after an arrow key, and after the list is worked
  /// out again, when the current row may have moved.
  void _revealCurrent() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _rowCount == 0) return;
      // The ends scroll all the way, so the first row shows its group's label and the last the list's padding.
      if (_current == 0 || _current == _rowCount - 1) {
        final position = _scroll.position;
        _scroll.jumpTo(_current == 0 ? position.minScrollExtent : position.maxScrollExtent);
        return;
      }
      final row = _rowKeys[_current]?.currentContext;
      if (row == null || !row.mounted) return;
      // One of the two scrolls, whichever side of the view the row is past.
      Scrollable.ensureVisible(row, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
      Scrollable.ensureVisible(row, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    });
  }

  void _choose(int index) {
    final PaletteChoice choice = _results.searchGameBanana
        ? PaletteSearchChoice(_query.text)
        : PaletteEntryChoice(_rows[index]);
    Navigator.of(context).pop(choice);
  }

  /// Turns the mod or the addon of [entry] on or off as its switch does, as the library holds it now. The question of
  /// a clash opens over the palette, which stays open.
  void _toggle(PaletteEntry entry) {
    final container = ProviderScope.containerOf(context, listen: false);
    switch (entry) {
      case ModEntry(:final modId):
        if (_bulkRunning) return;
        final mod = ref.read(modsProvider).where((m) => m.id == modId).firstOrNull;
        if (mod == null) return;
        unawaited(pressModSwitch(container, context.notify, context.loc, mod, askOver: context));
      case AddonEntry(:final id):
        final mod = ref.read(addonModsProvider)[id];
        if (mod == null || !addonSwitchIsLive(ref.read(addonWorkProvider), id)) return;
        unawaited(
          pressAddonSwitch(container, context.notify, context.loc, id, turnOn: !mod.isActive, askOver: context),
        );
      case CharacterEntry() || TagEntry() || PageEntry() || ActionEntry():
        break;
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final down = event is KeyDownEvent;
    final pressed = down || event is KeyRepeatEvent;
    if (!pressed) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
      _move(key == LogicalKeyboardKey.arrowDown ? 1 : -1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (down && _rowCount > 0) _choose(_current);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (down) Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    // The field keeps the focus: there is nothing in the palette to tab to.
    if (key == LogicalKeyboardKey.tab) return KeyEventResult.handled;
    if (key == LogicalKeyboardKey.space && _spaceIsTheList) {
      // Holding Space acts once. While the switch is greyed out it does nothing, and types nothing either.
      if (down) _toggle(_currentEntry!);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final mods = ref.watch(ordinaryModsProvider);
    final read = ref.watch(libraryProvider.select((library) => library.hasValue));
    // What the footer's Space goes by.
    ref.watch(allModsBulkRunningProvider);
    ref.watch(addonModsProvider);
    ref.watch(addonWorkProvider);
    final library = _librarySignature(mods, read);
    if (_text != _frozenText || library != _frozenLibrary) _refreeze(_text, library);

    final small = text.bodySmall?.copyWith(color: palette.text3);
    final current = _currentEntry;
    final run = current is ActionEntry;

    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: loc.t('palette.title'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: palette.divider))),
            child: Row(
              spacing: 12,
              children: [
                Icon(Icons.search_rounded, size: 18, color: palette.text3),
                Expanded(
                  child: Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: _onKey,
                    child: Semantics(
                      label: loc.t('palette.input_label'),
                      child: TextField(
                        controller: _field,
                        autofocus: true,
                        // The field keeps the focus whatever is clicked: a click outside the palette closes it, a
                        // row runs, and anything else in it (the Esc keycap, a label, the footer) leaves the keys
                        // with the field.
                        onTapOutside: (_) {},
                        style: ZenithType.of(context).commandInput.copyWith(color: palette.text),
                        // Bare: the input row is the field's box, so none of the theme's fill, border or height.
                        decoration: InputDecoration(
                          isCollapsed: true,
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          hintText: loc.t('shell.search.placeholder'),
                          hintStyle: ZenithType.of(context).commandInput.copyWith(color: palette.text3),
                        ),
                      ),
                    ),
                  ),
                ),
                const Keycap('Esc'),
              ],
            ),
          ),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 470),
              child: Semantics(
                container: true,
                label: loc.t('palette.results_label'),
                child: SingleChildScrollView(
                  controller: _scroll,
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 2,
                    children: _list(context, small),
                  ),
                ),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: palette.divider))),
            child: DefaultTextStyle.merge(
              style: small,
              child: Row(
                spacing: 18,
                children: [
                  _hint([const Keycap('↑'), const Keycap('↓')], loc.t('palette.footer_move')),
                  _hint([const Keycap('Enter')], loc.t(run ? 'palette.hint_run' : 'palette.hint_open')),
                  if (_spaceActs) _hint([const Keycap('Space')], loc.t('palette.footer_toggle')),
                  Expanded(
                    child: _query.actionsOnly
                        ? Text(
                            loc.t('palette.footer_actions_mode'),
                            textAlign: TextAlign.end,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : Text.rich(
                            TextSpan(
                              children: placeholderSentence(loc.t('palette.footer_actions_hint'), {
                                'key': TextSpan(
                                  text: '>',
                                  style: ZenithType.of(context).mono.copyWith(color: palette.textProse),
                                ),
                              }),
                            ),
                            textAlign: TextAlign.end,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _hint(List<Widget> keys, String label) =>
      Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [...keys, Text(label)]);

  GlobalKey _keyFor(int index) => _rowKeys.putIfAbsent(index, GlobalKey.new);

  List<Widget> _list(BuildContext context, TextStyle? small) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final query = _query.text;
    if (_results.searchGameBanana) {
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(
                loc.t('palette.no_results', params: {'query': query}),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: palette.text),
              ),
              Text(loc.t('palette.no_results_hint'), style: small),
            ],
          ),
        ),
        PaletteRow(
          key: _keyFor(0),
          leading: PaletteIconTile(destinationIcon(AppDestination.browse)),
          title: TextSpan(text: loc.t('palette.action_search_gamebanana', params: {'query': query})),
          current: true,
          hint: loc.t('palette.hint_open'),
          onTap: () => _choose(0),
          semanticLabel: loc.t('palette.action_search_gamebanana', params: {'query': query}),
        ),
      ];
    }
    if (_rows.isEmpty) {
      // Only `>` mode with no match gets here: anything else that matches nothing offers the search above.
      return [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(loc.t('palette.no_actions', params: {'query': query.substring(1).trim()}), style: small),
        ),
      ];
    }

    final children = <Widget>[];
    var index = 0;
    for (final (i, group) in _results.groups.indexed) {
      children.add(PaletteGroupLabel(_groupLabel(loc, group.group), first: i == 0));
      for (final entry in group.entries) {
        final at = index++;
        children.add(
          PaletteEntryRow(
            key: _keyFor(at),
            entry: entry,
            words: _query.words,
            current: at == _current,
            onTap: () => _choose(at),
            onToggle: () => _toggle(entry),
            pageLabel: (page) => _pageLabels[page] ?? '',
            globalLabel: (kind) => _globalLabels[kind] ?? '',
          ),
        );
      }
    }
    return children;
  }

  String _groupLabel(AppLocalizations loc, PaletteGroup group) => loc.t(switch (group) {
    PaletteGroup.favorites => 'library.grid.favorites',
    PaletteGroup.characters => 'palette.group_characters',
    PaletteGroup.mods => 'palette.group_mods',
    PaletteGroup.addons => 'navigation.addons',
    PaletteGroup.tags => 'palette.group_tags',
    PaletteGroup.pages => 'palette.group_pages',
    PaletteGroup.actions => 'palette.group_actions',
  });
}

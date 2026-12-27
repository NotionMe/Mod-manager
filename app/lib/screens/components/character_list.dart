import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../services/api_service.dart';
import '../../utils/categories.dart';
import '../../utils/member_names.dart';
import '../../utils/state_providers.dart';
import '../../utils/zzz_characters.dart';
import 'character_tile.dart';
import 'zenith_controls.dart';
import 'zenith_menu.dart';
import 'zenith_switch.dart';

/// The Library's left column: the built-in categories and unassigned mods, then every agent, each with how many mods
/// it holds. An agent with none is listed too, dimmed, so the list is the roster rather than a summary of the
/// library, unless "Hide empty" is switched on.
///
/// A mod card dropped on a row files the mod under that row. On an agent with members, a menu first asks which of
/// them, or the whole agent.
class CharacterList extends ConsumerStatefulWidget {
  const CharacterList({super.key, required this.onRetag, this.hideEmptyWriter});

  static const double width = 280;

  /// Files a dragged mod under a row: a roster id, a category id, or [unknownCharacterId] to unassign it, and under
  /// the member picked in the row's menu (null for the whole agent, or a row without members).
  final void Function(ModInfo mod, String groupId, String? member) onRetag;

  /// Persists "Hide empty". Defaults to [ApiService.setHideEmptyCharacters].
  final Future<void> Function(bool hide)? hideEmptyWriter;

  @override
  ConsumerState<CharacterList> createState() => _CharacterListState();
}

class _CharacterListState extends ConsumerState<CharacterList> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  bool _matches(String groupId, String name) {
    final query = _query.text.trim().toLowerCase();
    if (query.isEmpty) return true;
    if (name.toLowerCase().contains(query)) return true;
    return characterById(groupId)?.detectionTerms.any((t) => t.contains(query)) ?? false;
  }

  bool _passes(CharacterListFilter filter, LibraryGroupCounts counts) => switch (filter) {
    CharacterListFilter.all => true,
    CharacterListFilter.active => counts.active > 0,
    CharacterListFilter.updates => counts.updates > 0,
  };

  /// The provider first so the rows change this frame, then the write so the choice survives a restart.
  void _setHideEmpty(bool hide) {
    ref.read(hideEmptyCharactersProvider.notifier).state = hide;
    unawaited((widget.hideEmptyWriter ?? ApiService.setHideEmptyCharacters)(hide));
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final allCounts = ref.watch(libraryGroupCountsProvider);
    final filter = ref.watch(characterListFilterProvider);
    final hideEmpty = ref.watch(hideEmptyCharactersProvider);
    final current = ref.watch(currentCharacterIdProvider);
    final withUpdates = allCounts.values.where((c) => c.updates > 0).length;

    List<String> matching(Iterable<String> ids) => [
      for (final id in ids)
        if (_matches(id, libraryGroupName(id, loc)) && _passes(filter, allCounts[id] ?? LibraryGroupCounts.empty))
          id,
    ];
    // Until the first scan returns, every row reads as empty: the rows stay hidden, but nothing says they are.
    final scanned = ref.watch(libraryProvider.select((library) => library.hasValue));
    // The row on screen stays, so deleting a character's last mod doesn't take their row out from under their page.
    bool kept(String id) => (allCounts[id]?.mods ?? 0) > 0 || (scanned && id == current);
    final matchingAgents = matching(zzzCharacterIds);
    final matchingOthers = matching([for (final c in builtInCategories) c.id, unknownCharacterId]);
    final agents = hideEmpty ? matchingAgents.where(kept).toList() : matchingAgents;
    final others = hideEmpty ? matchingOthers.where(kept).toList() : matchingOthers;
    // Only the agents are counted, since the line saying so sits under them.
    final hiddenAgents = matchingAgents.length - agents.length;
    final hiddenOthers = matchingOthers.length - others.length;
    void showHidden() => _setHideEmpty(false);

    Widget chip(CharacterListFilter value, String key, {int? count}) => ZenithChip(
      label: loc.t(key),
      count: count,
      selected: filter == value,
      onTap: () => ref.read(characterListFilterProvider.notifier).state = value,
    );

    Widget row(String id) => _CharacterRow(
      key: ValueKey('character_$id'),
      groupId: id,
      name: libraryGroupName(id, loc),
      counts: allCounts[id] ?? LibraryGroupCounts.empty,
      selected: id == current,
      onTap: () {
        ref.read(selectedCharacterIdProvider.notifier).state = id;
        ref.read(characterPickedByUserProvider.notifier).state = true;
      },
      onRetag: (mod, member) => widget.onRetag(mod, id, member),
    );

    return Container(
      width: CharacterList.width,
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border(right: BorderSide(color: palette.divider)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                TextField(
                  controller: _query,
                  onChanged: (_) => setState(() {}),
                  style: text.bodyMedium?.copyWith(color: palette.text),
                  decoration: InputDecoration(
                    hintText: loc.t('library.list.filter_hint'),
                    prefixIcon: const Icon(Icons.search_rounded),
                  ),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    chip(CharacterListFilter.all, 'library.list.all'),
                    chip(CharacterListFilter.active, 'library.list.active'),
                    // No number before a check: "0 updates" and "not checked" are different claims.
                    chip(
                      CharacterListFilter.updates,
                      'library.list.updates',
                      count: ref.watch(modUpdateChecksProvider).isEmpty ? null : withUpdates,
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 2, 2, 0),
                  child: Row(
                    spacing: 10,
                    children: [
                      Expanded(
                        child: Text(
                          loc.t('library.list.hide_empty'),
                          style: text.bodySmall?.copyWith(color: palette.text2),
                        ),
                      ),
                      ZenithSwitch(
                        value: hideEmpty,
                        semanticLabel: loc.t('library.list.hide_empty'),
                        onChanged: _setHideEmpty,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: agents.isEmpty && others.isEmpty && !(scanned && hiddenAgents > 0)
                ? Padding(
                    padding: const EdgeInsets.all(20),
                    child: hiddenAgents + hiddenOthers == 0
                        ? Text(
                            loc.t('library.list.no_match'),
                            textAlign: TextAlign.center,
                            style: text.bodySmall?.copyWith(color: palette.text3),
                          )
                        // Something matched, and Hide empty is what took it away.
                        : scanned
                        ? _HiddenLine(loc.t('library.list.only_empty_match'), center: true, onShow: showHidden)
                        : const SizedBox.shrink(),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                    // The five other types first: a short block above the long roster, rather than at the end of it.
                    children: [
                      if (others.isNotEmpty) ...[
                        _Label(loc.t('library.list.other_types'), top: 6),
                        for (final id in others) row(id),
                      ],
                      if (agents.isNotEmpty || (scanned && hiddenAgents > 0)) ...[
                        _Label(loc.t('library.list.agents'), top: others.isEmpty ? 6 : 14),
                        for (final id in agents) row(id),
                      ],
                      if (scanned && hiddenAgents > 0)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
                          child: _HiddenLine(
                            loc.plural('library.list.hidden_agents', hiddenAgents, params: {'count': '$hiddenAgents'}),
                            onShow: showHidden,
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// What Hide empty is keeping off the list, with a Show link that turns it off.
class _HiddenLine extends StatelessWidget {
  const _HiddenLine(this.text, {required this.onShow, this.center = false});

  final String text;
  final VoidCallback onShow;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final style = Theme.of(context).textTheme.bodySmall;
    return Row(
      mainAxisAlignment: center ? MainAxisAlignment.center : MainAxisAlignment.start,
      children: [
        Flexible(child: Text('$text · ', style: style?.copyWith(color: palette.text3))),
        ZenithLink(context.loc.t('library.list.show_hidden'), onTap: onShow, style: style?.copyWith(color: palette.link)),
      ],
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text, {required this.top});

  final String text;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(10, top, 10, 6),
    child: Text(
      text.toUpperCase(),
      style: ZenithType.of(context).caps.copyWith(color: ZenithPalette.of(context).text3),
    ),
  );
}

class _CharacterRow extends StatelessWidget {
  const _CharacterRow({
    super.key,
    required this.groupId,
    required this.name,
    required this.counts,
    required this.selected,
    required this.onTap,
    required this.onRetag,
  });

  final String groupId;
  final String name;
  final LibraryGroupCounts counts;
  final bool selected;
  final VoidCallback onTap;
  final void Function(ModInfo mod, String? member) onRetag;

  /// Asks which member of the row's agent [mod] goes to, in a menu under the row: the whole agent, then each member,
  /// leaving out where it is already filed.
  void _pickMember(BuildContext context, ModInfo mod, CharacterData agent) {
    final loc = context.loc;
    final box = context.findRenderObject()! as RenderBox;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    final own = libraryGroupOf(mod.characterId) == groupId;
    final current = storedMember(mod.characterId, mod.characterMember);
    ZenithMenuEntry entry(String label, CharacterMember? member) => ZenithMenuEntry(
      label: label,
      leading: CharacterTile(
        groupId: groupId,
        member: member,
        size: 22,
        radius: 6,
        initialsStyle: ZenithType.of(context).initialsSmall,
      ),
      onSelected: () => onRetag(mod, member?.id),
    );
    unawaited(
      showZenithMenu(
        context,
        title: loc.t('library.members.menu_title', params: {'mod': mod.name}),
        anchor: anchor,
        items: [
          if (!own || current != null) entry(wholeAgentLabel(loc, agent.members.length), null),
          for (final member in agent.members)
            if (!own || current != member.id) entry(member.name, member),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final agent = membersOf(groupId).isEmpty ? null : characterById(groupId);

    return DragTarget<ModInfo>(
      // An agent with members takes its own mods too, to move them to another of its members.
      onWillAcceptWithDetails: (details) => agent != null || libraryGroupOf(details.data.characterId) != groupId,
      onAcceptWithDetails: (details) =>
          agent == null ? onRetag(details.data, null) : _pickMember(context, details.data, agent),
      builder: (context, candidates, _) {
        final dropping = candidates.isNotEmpty;
        final row = Material(
          color: selected ? palette.rowSelected : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: dropping ? palette.accent : (selected ? palette.line : Colors.transparent)),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            hoverColor: palette.rowHover,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                spacing: 12,
                children: [
                  CharacterTile(groupId: groupId),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyMedium?.copyWith(color: palette.text, fontWeight: FontWeight.w600),
                        ),
                        Text(libraryGroupMeta(loc, counts), style: text.bodySmall?.copyWith(color: palette.text3)),
                      ],
                    ),
                  ),
                  if (counts.updates > 0) const UpdateDot(),
                  if (counts.active > 0)
                    Tooltip(
                      message: loc.t('library.list.active_dot'),
                      child: const AccentDiamond(),
                    ),
                ],
              ),
            ),
          ),
        );
        return Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Semantics(
            selected: selected,
            child: Opacity(opacity: counts.mods == 0 && !selected && !dropping ? 0.5 : 1, child: row),
          ),
        );
      },
    );
  }
}

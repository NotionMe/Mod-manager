import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/button_feedback.dart';
import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../utils/categories.dart';
import '../../utils/member_names.dart';
import '../../utils/member_tabs.dart';
import '../../utils/state_providers.dart';
import '../../utils/zzz_characters.dart';
import '../dialogs/member_move_flow.dart';
import 'character_tile.dart';
import 'zenith_controls.dart';

/// The row of tiles under the header of an agent with members: Everything, the whole agent, then each member, each
/// with its mod count and what it wears now (`docs/library-screen.md` §18). Pressing a tile shows its mods.
///
/// Takes the agent rather than reading the roster, so its members' names and labels come from what it is given.
class MemberTabsBar extends ConsumerWidget {
  const MemberTabsBar({super.key, required this.agent, this.filesOver});

  final CharacterData agent;

  /// The tile files dragged in from the desktop are over ([memberTabAt]): the whole agent's or a member's reads
  /// "Add it here".
  final MemberTab? filesOver;

  /// The narrowest a tile other than Everything gets before the row wraps, the board's `flex-basis`.
  static const double minTileWidth = 150;
  static const double gap = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tiles = ref.watch(memberTilesProvider);
    final current = ref.watch(currentMemberTabProvider);
    final dragged = ref.watch(draggedModProvider);

    MemberTabTile tabTile(MemberTile tile) => MemberTabTile(
      key: ValueKey(tile.tab),
      agent: agent,
      tile: tile,
      selected: tile.tab == current,
      onTap: () => pickMemberTab(ProviderScope.containerOf(context, listen: false), agent.id, tile.tab),
      dropTarget: dragged != null && tabTakesMove(agent, tile.tab, dragged),
      filesOver: tile.tab == filesOver && tile.tab.kind != MemberTabKind.everything,
      onMove: tile.tab.kind == MemberTabKind.everything
          ? null
          : (mod) => unawaited(moveMod(context, ProviderScope.containerOf(context, listen: false), mod, tile.tab.member)),
    );
    // Marked for [memberTabAt], which finds the tile under files dragged in from the desktop.
    Widget tileFor(MemberTile tile) =>
        MetaData(metaData: _FileDropTile(tile.tab), behavior: HitTestBehavior.translucent, child: tabTile(tile));

    return ColoredBox(
      color: ZenithPalette.of(context).ground,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 14, 28, 12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // The board's flex-wrap: as many tiles to a line as fit, Everything at the width its words take and the
            // others at their basis; each line's tiles but Everything then share its width.
            final lines = <List<MemberTile>>[];
            var used = 0.0;
            for (final tile in tiles) {
              final width = tile.tab.kind == MemberTabKind.everything
                  ? tabTile(tile).naturalWidth(context)
                  : minTileWidth;
              if (lines.isEmpty || used + gap + width > constraints.maxWidth) {
                lines.add([tile]);
                used = width;
              } else {
                lines.last.add(tile);
                used += gap + width;
              }
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: gap,
              children: [
                for (final line in lines)
                  Row(
                    spacing: gap,
                    children: [
                      for (final tile in line)
                        if (tile.tab.kind != MemberTabKind.everything)
                          Expanded(child: tileFor(tile))
                        // Alone on a line narrower than its words, Everything takes the line and cuts them short.
                        else if (line.length == 1)
                          Flexible(child: tileFor(tile))
                        else
                          tileFor(tile),
                    ],
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The mark on each tile of a [MemberTabsBar], which [memberTabAt] looks for.
class _FileDropTile {
  const _FileDropTile(this.tab);

  final MemberTab tab;
}

/// The tile of a [MemberTabsBar] at [position], global, in [context]'s view: where files dragged in from the desktop
/// are, which the drop target reports only as a point. Null over anything else.
MemberTab? memberTabAt(BuildContext context, Offset position) {
  final result = HitTestResult();
  WidgetsBinding.instance.hitTestInView(result, position, View.of(context).viewId);
  for (final entry in result.path) {
    final target = entry.target;
    if (target is RenderMetaData && target.metaData is _FileDropTile) return (target.metaData as _FileDropTile).tab;
  }
  return null;
}

/// Whether [tab] of [agent] takes [mod]'s card to move it there: a mod of the agent dropped on the whole agent or a
/// member other than its own group. Everything is a way of looking, not a place.
bool tabTakesMove(CharacterData agent, MemberTab tab, ModInfo mod) =>
    tab.kind != MemberTabKind.everything && libraryGroupOf(mod.characterId) == agent.id && !tab.shows(mod);

/// One tile of [MemberTabsBar]. With [onMove] it takes a dragged card ([tabTakesMove]): outlined dashed while
/// [dropTarget], and filled, reading "Move it here", while the card is over it. Files dragged in from the desktop
/// fill it the same way, reading "Add it here", while [filesOver].
class MemberTabTile extends StatelessWidget {
  const MemberTabTile({
    super.key,
    required this.agent,
    required this.tile,
    required this.selected,
    required this.onTap,
    this.dropTarget = false,
    this.filesOver = false,
    this.onMove,
  });

  final CharacterData agent;
  final MemberTile tile;
  final bool selected;
  final VoidCallback onTap;

  /// A card being dragged could be dropped here.
  final bool dropTarget;

  /// Files dragged in from the desktop are over the tile, and a drop adds them here.
  final bool filesOver;

  /// Moves a card dropped on the tile here.
  final ValueChanged<ModInfo>? onMove;

  @override
  Widget build(BuildContext context) {
    final onMove = this.onMove;
    if (onMove == null) return _build(context, hot: filesOver);
    return DragTarget<ModInfo>(
      onWillAcceptWithDetails: (details) => tabTakesMove(agent, tile.tab, details.data),
      onAcceptWithDetails: (details) => onMove(details.data),
      builder: (context, candidates, _) => _build(context, hot: candidates.isNotEmpty || filesOver),
    );
  }

  /// The tile, [hot] while a card it takes, or files dragged in, are over it.
  Widget _build(BuildContext context, {required bool hot}) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final tab = tile.tab;
    final everything = tab.kind == MemberTabKind.everything;
    final name = memberTabName(loc, agent, tab);
    final (line: wornLine, :worn) = _line(loc);
    final line = hot ? loc.t(filesOver ? 'library.members.add_here' : 'library.members.move_here') : wornLine;
    final dashed = dropTarget && !hot;
    // Everything sizes to its words and the others share the line's width; any of them cuts its words short when
    // the room runs out.
    final nameAndDot = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: _dotGap,
      children: [
        Flexible(
          child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: _nameStyle(context)),
        ),
        if (tile.hasUpdate) const UpdateDot(),
      ],
    );
    final nameRow = Row(
      mainAxisSize: everything ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      spacing: _countGap,
      children: [
        if (everything)
          Flexible(child: nameAndDot)
        else
          Expanded(child: Align(alignment: Alignment.centerLeft, child: nameAndDot)),
        Text('${tile.count}', style: _countStyle(context)),
      ],
    );
    final lineRow = Row(
      mainAxisSize: everything ? MainAxisSize.min : MainAxisSize.max,
      spacing: _diamondGap,
      children: [
        if (worn && !hot) const AccentDiamond(),
        Flexible(
          child: Text(
            line,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: hot
                ? _lineStyle(context, false)?.copyWith(
                    color: palette.dropText,
                    fontWeight: FontWeight.w600,
                  )
                : _lineStyle(context, worn),
          ),
        ),
      ],
    );
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: [nameRow, lineRow],
    );

    const radius = BorderRadius.all(Radius.circular(11));
    final shape = RoundedRectangleBorder(
      borderRadius: radius,
      side: dashed
          ? BorderSide.none
          : BorderSide(
              color: hot
                  ? palette.accent
                  : selected
                  ? Color.lerp(palette.card, palette.accent, 0.5)!
                  : palette.outline,
            ),
    );
    final face = CharacterTile(
      groupId: everything ? unknownCharacterId : agent.id,
      member: agent.member(tab.member),
      icon: everything ? Icons.grid_view_rounded : null,
      size: _faceSize,
      radius: 9,
      initialsStyle: ZenithType.of(context).initialsMedium,
    );
    final content = SizedBox(
      height: 58,
      child: Padding(
        padding: EdgeInsets.only(left: _padLeft, right: _padRight),
        child: Row(
          mainAxisSize: everything ? MainAxisSize.min : MainAxisSize.max,
          spacing: _faceGap,
          children: [face, if (everything) Flexible(child: words) else Expanded(child: words)],
        ),
      ),
    );
    final material = Material(
      color: hot
          ? Color.lerp(palette.card, palette.accent, 0.18)!
          : selected
          ? Color.lerp(palette.card, palette.accent, 0.11)!
          : palette.card,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: selected || hot ? Colors.transparent : palette.rowHover,
        // The board's 1px dashed border, drawn over the tile's ground.
        child: dashed ? DashedBox.outline(color: palette.check, radius: 11, child: content) : content,
      ),
    );
    final body = KeyboardFocusRing(
      shape: const RoundedRectangleBorder(borderRadius: radius),
      child: hot
          // The board's 3px ring of the accent around the tile under the card.
          ? DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                boxShadow: [BoxShadow(color: palette.accent.withValues(alpha: 0.22), spreadRadius: 3)],
              ),
              child: material,
            )
          : material,
    );

    final tip = _tooltip(loc);
    final labelled = Semantics(
      container: true,
      button: true,
      selected: selected,
      label: loc.plural(
        'library.members.tile_aria',
        tile.count,
        params: {'name': name, 'count': '${tile.count}', 'what': _spoken(loc, wornLine)},
      ),
      excludeSemantics: true,
      onTap: onTap,
      child: body,
    );
    return tip == null ? labelled : Tooltip(message: tip, child: labelled);
  }

  static const double _faceSize = 34;
  static const double _faceGap = 10;
  static const double _padLeft = 10;
  static const double _dotGap = 6;
  static const double _countGap = 10;
  static const double _diamondGap = 7;
  double get _padRight => tile.tab.kind == MemberTabKind.everything ? 16 : 12;

  TextStyle? _nameStyle(BuildContext context) => Theme.of(context).textTheme.bodyMedium?.copyWith(
    color: ZenithPalette.of(context).text,
    fontWeight: FontWeight.w600,
  );

  TextStyle _countStyle(BuildContext context) =>
      ZenithType.of(context).monoSmall.copyWith(color: ZenithPalette.of(context).text3, fontWeight: FontWeight.w500);

  TextStyle? _lineStyle(BuildContext context, bool worn) {
    final palette = ZenithPalette.of(context);
    return Theme.of(context).textTheme.bodySmall?.copyWith(color: worn ? palette.textProse : palette.text3);
  }

  /// The width this tile draws at when it takes the width of its words, as Everything does: its padding and face,
  /// then the wider of its two lines.
  double naturalWidth(BuildContext context) {
    final loc = context.loc;
    final (:line, :worn) = _line(loc);
    double measure(String words, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: words, style: DefaultTextStyle.of(context).style.merge(style)),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final nameRow =
        measure(memberTabName(loc, agent, tile.tab), _nameStyle(context)) +
        (tile.hasUpdate ? _dotGap + UpdateDot.size : 0) +
        _countGap +
        measure('${tile.count}', _countStyle(context));
    final lineRow = (worn ? AccentDiamond.size + _diamondGap : 0) + measure(line, _lineStyle(context, worn));
    return (_padLeft + _faceSize + _faceGap + math.max(nameRow, lineRow) + _padRight).ceilToDouble();
  }

  /// What a screen reader hears for the line under the name: how many are on for Everything, which mods are on for
  /// the whole agent, and what a member wears, or "none active" and "default look" in lower case.
  String _spoken(AppLocalizations loc, String line) {
    final wearing = tile.wearing;
    final mods = _wornNames(loc);
    return switch (tile.tab.kind) {
      MemberTabKind.everything => line,
      MemberTabKind.whole =>
        wearing.isEmpty
            ? loc.t('library.members.aria_none_active')
            : loc.plural('library.members.aria_on', wearing.length, params: {'mods': mods}),
      MemberTabKind.member =>
        wearing.isEmpty
            ? loc.t('library.members.aria_default_look')
            : loc.t('library.members.aria_wears', params: {'mods': mods}),
    };
  }

  /// The line under the name: Everything how many are on, the whole agent and a member the first mod it wears with
  /// the rest counted, or what it looks like with none. [worn] is whether that is a mod, drawn after the diamond.
  ({String line, bool worn}) _line(AppLocalizations loc) {
    final wearing = tile.wearing;
    if (tile.tab.kind == MemberTabKind.everything) {
      return (
        line: loc.plural('library.members.active', wearing.length, params: {'count': '${wearing.length}'}),
        worn: false,
      );
    }
    if (wearing.isEmpty) {
      final whole = tile.tab.kind == MemberTabKind.whole;
      return (line: loc.t(whole ? 'library.members.none_active' : 'library.members.default_look'), worn: false);
    }
    return (line: _wornText(loc), worn: true);
  }

  String _wornText(AppLocalizations loc) {
    final wearing = tile.wearing;
    if (wearing.length == 1) return wearing.single.name;
    return loc.t('library.members.wears_more', params: {'mod': wearing.first.name, 'count': '${wearing.length - 1}'});
  }

  String _wornNames(AppLocalizations loc) => namesList(loc, [for (final m in tile.wearing) m.name]);

  /// Every mod the tile wears by name, and for a member wearing only mods for the whole agent, that they are.
  String? _tooltip(AppLocalizations loc) {
    final wearing = tile.wearing;
    if (wearing.isEmpty || tile.tab.kind == MemberTabKind.everything) return null;
    final mods = _wornNames(loc);
    final whole = wholeAgentLabel(loc, agent.members.length, inline: true);
    if (tile.tab.kind == MemberTabKind.whole) {
      return loc.t('library.members.tip_whole', params: {'mods': mods, 'whole': whole});
    }
    if (wearing.every((m) => !tile.tab.shows(m))) {
      return loc.t('library.members.tip_worn_whole', params: {'mods': mods, 'whole': whole});
    }
    return mods;
  }
}

/// What [tab] of [agent] is called: "Everything", the whole agent's word ("All three"), or the member's name.
String memberTabName(AppLocalizations loc, CharacterData agent, MemberTab tab) => switch (tab.kind) {
  MemberTabKind.everything => loc.t('library.members.everything'),
  MemberTabKind.whole => wholeAgentLabel(loc, agent.members.length),
  MemberTabKind.member => agent.member(tab.member)?.name ?? '',
};

/// The title over one group's mods on Everything: whose they are, how many the section shows, and a button to find
/// more for them.
class MemberSectionHead extends StatelessWidget {
  const MemberSectionHead({
    super.key,
    required this.agent,
    required this.tab,
    required this.count,
    required this.onFindMods,
  });

  final CharacterData agent;
  final MemberTab tab;
  final int count;
  final VoidCallback onFindMods;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final whole = tab.kind == MemberTabKind.whole;
    final member = agent.member(tab.member);
    final names = memberNames(loc, agent);
    final meta = whole
        ? loc.plural('library.members.section_whole_meta', count, params: {'count': '$count', 'names': names})
        : loc.plural('library.list.mods', count, params: {'count': '$count'});
    final who = member?.name ?? wholeAgentLabel(loc, agent.members.length, inline: true);

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 36),
      child: Row(
        spacing: 12,
        children: [
          CharacterTile(
            groupId: agent.id,
            member: member,
            size: 34,
            radius: 9,
            initialsStyle: ZenithType.of(context).initialsMedium,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(memberTabName(loc, agent, tab), style: text.titleMedium?.copyWith(color: palette.text)),
                Text(meta, style: text.bodySmall?.copyWith(color: palette.text3)),
              ],
            ),
          ),
          IconButton(
            style: smallButtonStyle(context, iconOnly: true),
            tooltip: loc.t('library.members.section_find', params: {'who': who}),
            icon: const Icon(Icons.explore_outlined),
            onPressed: onFindMods,
          ),
        ],
      ),
    );
  }
}

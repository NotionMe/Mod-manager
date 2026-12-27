import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/loadout.dart';
import '../../utils/loadout_plan.dart';
import '../../utils/member_names.dart';
import '../../utils/zzz_characters.dart';
import '../components/character_tile.dart';
import '../components/zenith_controls.dart';

/// What Apply does to one mod, which picks its chip's look.
enum LoadoutChipKind { staysOn, turnsOn, turnsOff, missing }

/// The width of the character column, and of the gap after it.
const double _whoWidth = 210;
const double _columnGap = 16;

/// The page's side padding, shared by the header, the column labels and the rows.
const double loadoutPagePadding = 32;

/// A mod's chip on a loadout's row (the board's `.mc`), or with [legend] the smaller one in the column labels' key.
class LoadoutChip extends StatelessWidget {
  const LoadoutChip({
    super.key,
    required this.kind,
    required this.label,
    this.semanticLabel,
    this.legend = false,
    this.forWho,
  });

  final LoadoutChipKind kind;
  final String label;
  final String? semanticLabel;
  final bool legend;

  /// Who of an agent with members the mod is for, as `filingParts` builds it (" · Eldreda", " · all three"), drawn quieter after [label].
  final String? forWho;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final mono = ZenithType.of(context).mono.copyWith(fontWeight: FontWeight.w600);
    final base = legend ? text.labelSmall!.copyWith(fontWeight: FontWeight.w500, letterSpacing: 0) : text.bodySmall!;
    final radius = BorderRadius.circular(7);

    final (Color? fill, Color? border, Color ink, Widget marker) = switch (kind) {
      LoadoutChipKind.staysOn => (palette.chip, palette.line, palette.textProse, const AccentDiamond()),
      LoadoutChipKind.turnsOn => (
          palette.chipAdded.background,
          palette.chipAdded.border,
          palette.chipAdded.foreground,
          Text('+', style: mono.copyWith(color: palette.chipAdded.foreground)),
        ),
      LoadoutChipKind.turnsOff => (null, null, palette.text3, Text('−', style: mono.copyWith(color: palette.text3))),
      LoadoutChipKind.missing => (null, palette.line, palette.text3, Icon(Icons.link_off_rounded, size: 12, color: palette.text3)),
    };
    final struck = base.copyWith(
      decoration: kind == LoadoutChipKind.turnsOff ? TextDecoration.lineThrough : null,
      decorationColor: palette.grip,
    );
    final word = Text(label, maxLines: 1, softWrap: false, style: struck.copyWith(color: ink));
    Widget chip = Container(
      height: legend ? 20 : 26,
      padding: EdgeInsets.symmetric(horizontal: legend ? 7 : 10),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: radius,
        border: border == null ? null : Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: legend ? 5 : 7,
        children: [
          marker,
          Flexible(child: word),
          if (forWho case final who?)
            Text(
              who.trim(),
              maxLines: 1,
              softWrap: false,
              style: struck.copyWith(color: palette.text3),
            ),
        ],
      ),
    );
    if (kind == LoadoutChipKind.turnsOff) chip = DashedBox.outline(color: palette.edge, radius: 7, child: chip);
    if (kind == LoadoutChipKind.missing) {
      chip = Tooltip(message: context.loc.t('loadouts.missing_tooltip'), child: chip);
    }
    return Semantics(label: semanticLabel ?? label, excludeSemantics: true, child: chip);
  }
}

/// "7 characters · 10 mods", counting what [loadout] holds and nothing else (`docs/loadouts.md` §7), or Vanilla's "Every mod off".
String loadoutSummary(AppLocalizations loc, Loadout loadout, List<ModInfo> library) {
  if (loadout.isVanilla) return loc.t('loadouts.vanilla_summary');
  final characters = entriesByGroup(loadout.entries, library).length;
  final mods = loadout.entries.length;
  return [
    loc.plural('loadouts.characters', characters, params: {'count': '$characters'}),
    loc.plural('library.list.mods', mods, params: {'count': '$mods'}),
  ].join(' · ');
}

/// The key to the chips, beside the column labels.
class LoadoutLegend extends StatelessWidget {
  const LoadoutLegend({super.key});

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return Semantics(
      container: true,
      label: loc.t('loadouts.legend_label'),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 14,
        children: [
          LoadoutChip(kind: LoadoutChipKind.staysOn, label: loc.t('loadouts.stays_on'), legend: true),
          LoadoutChip(kind: LoadoutChipKind.turnsOn, label: loc.t('loadouts.turns_on'), legend: true),
          LoadoutChip(kind: LoadoutChipKind.turnsOff, label: loc.t('loadouts.turns_off'), legend: true),
        ],
      ),
    );
  }
}

/// The labels over the rows: Character, Mods in this loadout, and the key to the chips.
class LoadoutColumnLabels extends StatelessWidget {
  const LoadoutColumnLabels({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final caps = ZenithType.of(context).caps.copyWith(color: palette.text3);
    final loc = context.loc;
    return Container(
      padding: const EdgeInsets.fromLTRB(loadoutPagePadding, 14, loadoutPagePadding, 8),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: palette.rowDivider))),
      child: Row(
        children: [
          SizedBox(width: _whoWidth, child: Text(loc.t('loadouts.column_character').toUpperCase(), style: caps)),
          const SizedBox(width: _columnGap),
          Expanded(child: Text(loc.t('loadouts.column_mods').toUpperCase(), style: caps)),
          const LoadoutLegend(),
        ],
      ),
    );
  }
}

/// One row of a loadout's page: who on the left, their mods' lines in the middle, and [trailing] on the right.
/// A row with a change is washed in the accent.
class _RowFrame extends StatelessWidget {
  const _RowFrame({required this.who, required this.lines, required this.changes, this.trailing});

  final Widget who;
  final List<Widget> lines;
  final bool changes;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: loadoutPagePadding, vertical: 12),
      decoration: BoxDecoration(
        color: changes ? Color.lerp(palette.ground, palette.accent, .05) : null,
        border: Border(bottom: BorderSide(color: palette.rowDivider)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: _whoWidth, child: who),
          const SizedBox(width: _columnGap),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: lines),
            ),
          ),
          const SizedBox(width: _columnGap),
          SizedBox(width: 30, child: trailing),
        ],
      ),
    );
  }
}

/// A tile and two lines of text: the character's name and what is under it.
class _Who extends StatelessWidget {
  const _Who({required this.tile, required this.name, required this.sub});

  final Widget tile;
  final String name;
  final String sub;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 34),
      child: Row(
        spacing: 12,
        children: [
          tile,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium?.copyWith(color: palette.text, fontWeight: FontWeight.w600),
                ),
                Text(sub, maxLines: 1, softWrap: false, style: text.bodySmall?.copyWith(color: palette.text3)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One line of chips, after an optional [label] [labelWidth] wide and an optional italic [none].
class _Line extends StatelessWidget {
  const _Line({required this.chips, this.label, this.labelWidth = 78, this.none});

  final List<Widget> chips;
  final String? label;
  final double labelWidth;
  final String? none;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final small = Theme.of(context).textTheme.bodySmall;
    return Container(
      constraints: const BoxConstraints(minHeight: 26),
      alignment: Alignment.centerLeft,
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (label case final label?)
            SizedBox(
              width: labelWidth,
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: small?.copyWith(color: palette.text3)),
            ),
          if (none case final none?)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Text(none, style: small?.copyWith(color: palette.text3, fontStyle: FontStyle.italic)),
            ),
          ...chips,
        ],
      ),
    );
  }
}

List<Widget> _chips(AppLocalizations loc, LoadoutMemberLine line) => [
      for (final mod in line.stays)
        LoadoutChip(
          kind: LoadoutChipKind.staysOn,
          label: mod.name,
          semanticLabel: loc.t('loadouts.chip_stays', params: {'mod': mod.name}),
        ),
      for (final mod in line.turnsOn)
        LoadoutChip(
          kind: LoadoutChipKind.turnsOn,
          label: mod.name,
          semanticLabel: loc.t('loadouts.chip_turns_on', params: {'mod': mod.name}),
        ),
      for (final entry in line.missing)
        LoadoutChip(
          kind: LoadoutChipKind.missing,
          label: entry.name,
          semanticLabel: loc.t('loadouts.chip_missing', params: {'mod': entry.name}),
        ),
      for (final mod in line.turnsOff)
        LoadoutChip(
          kind: LoadoutChipKind.turnsOff,
          label: mod.name,
          semanticLabel: loc.t('loadouts.chip_turns_off', params: {'mod': mod.name}),
        ),
    ];

/// The row of a character or category in the loadout, with an × that takes it out when [onTakeOut] is given.
///
/// An agent with members has a line for the whole agent and one per member.
/// A member line with none of its mods in the set says what that member wears instead.
class LoadoutGroupRowView extends StatelessWidget {
  const LoadoutGroupRowView({
    super.key,
    required this.row,
    required this.modCount,
    required this.loadoutName,
    this.onTakeOut,
  });

  final LoadoutGroupRow row;

  /// How many mods the group has in the library.
  final int modCount;
  final String loadoutName;
  final VoidCallback? onTakeOut;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final name = libraryGroupName(row.groupId, loc);
    final members = membersOf(row.groupId);
    bool holds(LoadoutMemberLine line) => line.stays.isNotEmpty || line.turnsOn.isNotEmpty || line.missing.isNotEmpty;

    final List<Widget> lines;
    if (members.isEmpty) {
      lines = [for (final line in row.lines) _Line(chips: _chips(loc, line))];
    } else {
      final whole = row.lines.firstWhere((line) => line.member == null);
      final worn = [for (final mod in [...whole.stays, ...whole.turnsOn]) mod.name];
      lines = [
        for (final line in row.lines)
          _Line(
            label: line.member == null ? wholeAgentLabel(loc, members.length) : memberOf(row.groupId, line.member)!.name,
            none: holds(line)
                ? null
                : line.member == null
                    ? loc.t('loadouts.none')
                    : worn.isNotEmpty
                        ? loc.t('loadouts.wears', params: {'mods': namesList(loc, worn)})
                        : loc.t('library.members.default_look'),
            chips: _chips(loc, line),
          ),
      ];
    }

    final sub = [
      loc.plural('library.list.mods', modCount, params: {'count': '$modCount'}),
      if (members.isNotEmpty) loc.plural('loadouts.members', members.length, params: {'count': '${members.length}'}),
    ].join(' · ');
    final takeOut = loc.t('loadouts.take_out', params: {'character': name, 'loadout': loadoutName});

    return _RowFrame(
      changes: row.changes,
      who: _Who(tile: CharacterTile(groupId: row.groupId, size: 34), name: name, sub: sub),
      lines: lines,
      trailing: onTakeOut == null
          ? null
          : IconButton(
              style: smallButtonStyle(context, iconOnly: true).copyWith(
                foregroundColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.hovered) ? palette.text : palette.text3,
                ),
              ),
              tooltip: takeOut,
              onPressed: onTakeOut,
              icon: const Icon(Icons.close_rounded),
            ),
    );
  }
}

/// The row after the loadout's rows that change: every character outside the loadout with mods on, which Apply turns off.
class LoadoutNotInRowView extends StatelessWidget {
  const LoadoutNotInRowView({super.key, required this.rows, required this.loadoutName});

  /// The `outside` rows of `loadoutRows`.
  final List<LoadoutGroupRow> rows;
  final String loadoutName;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return _RowFrame(
      changes: true,
      who: _Who(
        tile: const CharacterTile(groupId: unknownCharacterId, size: 34, icon: Icons.person_outline_rounded),
        name: loc.t('loadouts.not_in', params: {'loadout': loadoutName}),
        sub: loc.t('loadouts.not_in_sub'),
      ),
      lines: [
        for (final row in rows)
          _Line(
            label: libraryGroupName(row.groupId, loc),
            labelWidth: 120,
            chips: [
              for (final line in row.lines)
                for (final mod in line.turnsOff)
                  LoadoutChip(
                    kind: LoadoutChipKind.turnsOff,
                    label: mod.name,
                    semanticLabel: loc.t(
                      'loadouts.chip_turns_off_for',
                      params: {'mod': mod.name, 'character': libraryGroupName(row.groupId, loc)},
                    ),
                  ),
            ],
          ),
      ],
    );
  }
}

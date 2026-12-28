import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/palette.dart';
import '../../../core/type_scale.dart';
import '../../../l10n/app_localizations.dart';
import '../../../services/addons/addon_catalog.dart';
import '../../../services/addons/addon_presence.dart';
import '../../../services/palette_search.dart';
import '../../../utils/addon_providers.dart';
import '../../../utils/member_names.dart';
import '../../../utils/state_providers.dart';
import '../../shell/app_sidebar.dart' show destinationIcon;
import '../../shell/keycap.dart';
import '../character_tile.dart';
import '../downloads_button.dart' show kDownloadsIcon;
import '../mod_thumb.dart';
import '../zenith_controls.dart';
import 'palette_actions.dart';

/// The Downloads row of the palette's Pages, which opens the panel rather than a page.
enum PalettePanel { downloads }

/// [text] with the ranges [words] match drawn in the accent at 600.
TextSpan paletteHighlighted(BuildContext context, String text, List<String> words) {
  final mark = TextStyle(color: ZenithPalette.of(context).accent, fontWeight: FontWeight.w600);
  final spans = <TextSpan>[];
  var at = 0;
  for (final range in paletteHighlights(text, words)) {
    if (range.start > at) spans.add(TextSpan(text: text.substring(at, range.start)));
    spans.add(TextSpan(text: text.substring(range.start, range.end), style: mark));
    at = range.end;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return TextSpan(children: spans);
}

/// A group's label above its rows, upper-cased.
class PaletteGroupLabel extends StatelessWidget {
  const PaletteGroupLabel(this.label, {super.key, required this.first});

  final String label;

  /// The first label of the list, which stands closer to the field.
  final bool first;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(12, first ? 8 : 12, 12, 4),
    // The board's label takes the running text's line height.
    child: CapsLabel(label, height: 1.45),
  );
}

/// A 28px tile in `raised` with an icon, which a tag, a page or an action leads with.
class PaletteIconTile extends StatelessWidget {
  const PaletteIconTile(this.icon, {super.key});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(color: palette.raised, borderRadius: BorderRadius.circular(7)),
      child: Icon(icon, size: 16, color: palette.text2),
    );
  }
}

/// One row of the palette's list. The current row is filled and ringed and names what Enter does; the pointer over
/// a row paints it and does not move the current row.
class PaletteRow extends StatefulWidget {
  const PaletteRow({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.badges = const [],
    required this.current,
    required this.hint,
    required this.onTap,
    required this.semanticLabel,
    this.semanticActions,
  });

  final Widget leading;
  final InlineSpan title;
  final InlineSpan? subtitle;
  final List<Widget> badges;
  final bool current;

  /// What Enter does on this row, drawn while it is current: Open or Run.
  final String hint;
  final VoidCallback onTap;
  final String semanticLabel;
  final Map<CustomSemanticsAction, VoidCallback>? semanticActions;

  @override
  State<PaletteRow> createState() => _PaletteRowState();
}

class _PaletteRowState extends State<PaletteRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final small = text.bodySmall?.copyWith(color: palette.text3);
    final trailing = [
      ...widget.badges,
      if (widget.current)
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [Text(widget.hint, style: small), const Keycap('Enter')],
        ),
    ];
    return Semantics(
      button: true,
      selected: widget.current,
      label: widget.semanticLabel,
      customSemanticsActions: widget.semanticActions,
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: widget.current
                  ? palette.commandCurrent
                  : _hover
                  ? palette.rowHover
                  : null,
              borderRadius: BorderRadius.circular(9),
            ),
            foregroundDecoration: widget.current
                ? BoxDecoration(
                    border: Border.all(color: palette.fieldBorder),
                    borderRadius: BorderRadius.circular(9),
                  )
                : null,
            child: Row(
              spacing: 12,
              children: [
                widget.leading,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text.rich(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodyMedium?.copyWith(color: palette.text),
                      ),
                      if (widget.subtitle case final subtitle?)
                        Text.rich(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                    ],
                  ),
                ),
                if (trailing.isNotEmpty) Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: trailing),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A row of the results, drawn from the library as it is now: a mod's Active and Update badges and a character's
/// counts change while the row stays where it is.
class PaletteEntryRow extends ConsumerWidget {
  const PaletteEntryRow({
    super.key,
    required this.entry,
    required this.words,
    required this.current,
    required this.onTap,
    required this.onToggle,
    required this.pageLabel,
    required this.globalLabel,
  });

  final PaletteEntry entry;

  /// The query's words, drawn in the accent where they match.
  final List<String> words;
  final bool current;
  final VoidCallback onTap;

  /// Turns the mod or the addon of the row on or off, as Space does.
  final VoidCallback onToggle;

  /// A page row's label, as it was searched.
  final String Function(Object page) pageLabel;

  /// A global action's sentence, as it was searched.
  final String Function(PaletteActionKind kind) globalLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final open = loc.t('palette.hint_open');
    // A badge's label is read in the row's own label too, since the row's semantics leave its children out.
    Widget row({
      required Widget leading,
      required String title,
      String? subtitle,
      List<(String, TonePair)> badges = const [],
      String? hint,
      Map<CustomSemanticsAction, VoidCallback>? actions,
    }) => PaletteRow(
      leading: leading,
      title: paletteHighlighted(context, title, words),
      subtitle: subtitle == null ? null : paletteHighlighted(context, subtitle, words),
      badges: [for (final (label, tone) in badges) ZenithBadge(label: label, tone: tone, small: true)],
      current: current,
      hint: hint ?? open,
      onTap: onTap,
      semanticLabel: [title, ?subtitle, for (final (label, _) in badges) label].join(', '),
      semanticActions: actions,
    );

    switch (entry) {
      case CharacterEntry(:final groupId):
        final read = ref.watch(libraryProvider.select((library) => library.hasValue));
        final counts = ref.watch(libraryGroupCountsProvider)[groupId] ?? LibraryGroupCounts.empty;
        return row(
          leading: CharacterTile(groupId: groupId, size: 28, radius: 7, initialsStyle: ZenithType.of(context).initialsCompact),
          title: libraryGroupName(groupId, loc),
          // Before the first read every row would say "No mods yet".
          subtitle: read ? libraryGroupMeta(loc, counts) : null,
        );
      case ModEntry(:final modId, :final tagShown):
        final mod = ref.watch(modsProvider).where((m) => m.id == modId).firstOrNull;
        if (mod == null) return const SizedBox.shrink();
        final update = ref.watch(modUpdateChecksProvider)[mod.id]?.hasUpdate ?? false;
        final line = modCharacterName(mod, loc);
        return row(
          leading: ModThumb(mod: mod, width: 28, height: 28, radius: 7),
          title: mod.name,
          subtitle: tagShown == null ? line : '$line · $tagShown',
          badges: [
            if (mod.isActive) (loc.t('library.card.active'), palette.badgeOn),
            if (update) (loc.t('palette.badge_update'), palette.badgeUpdate),
          ],
          actions: {CustomSemanticsAction(label: loc.t('library.card.toggle', params: {'name': mod.name})): onToggle},
        );
      case AddonEntry(:final id, :final settingShown):
        final name = addonCatalog[id]!.name;
        final state = ref.watch(addonStateProvider(id));
        final active = ref.watch(addonModsProvider.select((addons) => addons[id]?.isActive ?? false));
        final live = ref.watch(addonWorkProvider.select((work) => addonSwitchIsLive(work, id)));
        return row(
          leading: PaletteIconTile(destinationIcon(AppDestination.addons)),
          title: name,
          subtitle: [
            loc.t('addons.addon'),
            ?settingShown,
            if (state.presence == AddonPresence.notInstalled) loc.t('addons.not_installed'),
          ].join(' · '),
          badges: [
            if (active) (loc.t('library.card.active'), palette.badgeOn),
            if (state.hasUpdate) (loc.t('palette.badge_update'), palette.badgeUpdate),
          ],
          actions: state.presence == AddonPresence.installed && live
              ? {CustomSemanticsAction(label: loc.t('library.card.toggle', params: {'name': name})): onToggle}
              : null,
        );
      case TagEntry(:final tag, :final count):
        return row(
          leading: const PaletteIconTile(Icons.sell_outlined),
          title: tag,
          subtitle: loc.plural('library.list.mods', count, params: {'count': '$count'}),
        );
      case PageEntry(:final page):
        return row(
          leading: PaletteIconTile(switch (page) {
            final AppDestination destination => destinationIcon(destination),
            PalettePanel.downloads => kDownloadsIcon,
            _ => destinationIcon(AppDestination.settings),
          }),
          title: pageLabel(page),
        );
      case final ActionEntry action:
        final modName = switch (action.modId) {
          final id? => ref.watch(modsProvider).where((m) => m.id == id).firstOrNull?.name,
          null => null,
        };
        final contextual = action.groupId != null;
        return row(
          leading: PaletteIconTile(paletteActionIcon(action.kind)),
          title: contextual ? paletteContextualLabel(loc, action, modName: modName) : globalLabel(action.kind),
          hint: loc.t('palette.hint_run'),
        );
    }
  }
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/loadout.dart';
import '../../utils/addon_providers.dart';
import '../../utils/loadout_plan.dart';
import '../../utils/member_names.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../components/zenith_menu.dart';
import '../shell/keycap.dart' show placeholderSentence;
import 'apply_loadout.dart';
import 'delete_loadout_dialog.dart';
import 'loadout_name_dialog.dart';
import 'loadout_rows.dart';
import 'loadout_undo.dart';
import 'save_loadout_dialog.dart';

/// One loadout's side of the Loadouts page: its name, what Apply would change, and a row per character it changes (`docs/loadouts.md` §5.4).
class LoadoutDetail extends ConsumerWidget {
  const LoadoutDetail({super.key, required this.loadout});

  final Loadout loadout;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(ordinaryModsProvider);
    final groupCounts = ref.watch(libraryGroupCountsProvider);
    // Before the first scan the library reads empty, so the counts and rows wait for it.
    final scanned = ref.watch(libraryProvider.select((library) => library.hasValue));
    final rows = scanned ? loadoutRows(loadout, library) : null;
    final counts = scanned ? applyCounts(loadout, library) : null;
    Widget groupRow(BuildContext context, LoadoutGroupRow row) => LoadoutGroupRowView(
          key: ValueKey('row_${row.groupId}'),
          row: row,
          modCount: groupCounts[row.groupId]?.mods ?? 0,
          loadoutName: loadout.name,
          onTakeOut: () => unawaited(takeOutOfLoadout(context, loadout, row.groupId)),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(loadout: loadout, counts: counts),
        if (!loadout.isVanilla) _Hint(name: loadout.name),
        const LoadoutColumnLabels(),
        Expanded(
          child: ListView(
            children: [
              // Every row Apply changes comes first, so a long loadout doesn't push the changes out of view.
              if (rows != null) ...[
                for (final row in rows.inLoadout)
                  if (row.changes) groupRow(context, row),
                if (rows.outside.isNotEmpty) LoadoutNotInRowView(rows: rows.outside, loadoutName: loadout.name),
                for (final row in rows.inLoadout)
                  if (!row.changes) groupRow(context, row),
              ],
              const SizedBox(height: 28),
            ],
          ),
        ),
      ],
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header({required this.loadout, required this.counts});

  final Loadout loadout;

  /// What Apply would change, or null before the library's first scan, which leaves the line out and Apply disabled.
  final ({int on, int off, int characters})? counts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final loc = context.loc;
    final counts = this.counts;
    final changes = counts != null && counts.on + counts.off > 0;
    final blocked = watchBulkActionBlocked(ref);

    return Container(
      padding: const EdgeInsets.fromLTRB(loadoutPagePadding, 24, loadoutPagePadding, 18),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: palette.divider))),
      child: Wrap(
        spacing: 16,
        runSpacing: 12,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.end,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              // The board's title takes the page's 1.45 line height.
              Text(loadout.name, style: text.headlineLarge?.copyWith(color: palette.text, height: 1.45)),
              if (counts != null)
                Text.rich(
                  TextSpan(children: _summary(loc, palette, counts)),
                  style: text.bodyMedium?.copyWith(color: palette.text2),
                ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              // Vanilla can't be renamed, duplicated, deleted or saved into.
              if (!loadout.isVanilla) ...[
                Semantics(
                  label: loc.t('loadouts.more_label', params: {'loadout': loadout.name}),
                  child: Builder(
                    builder: (button) => IconButton(
                      style: IconButton.styleFrom(fixedSize: const Size(36, 36), foregroundColor: palette.text2),
                      tooltip: loc.t('loadouts.more_tooltip'),
                      onPressed: () => _openMenu(button),
                      icon: const Icon(Icons.more_horiz_rounded),
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  // Before the first scan, or while a bulk action or a switch press switches mods, what is on isn't the user's setup.
                  onPressed: counts != null && !blocked ? () => unawaited(showSaveLoadout(context, into: loadout)) : null,
                  icon: const Icon(Icons.sync_rounded),
                  label: Text(loc.t('loadouts.save_into', params: {'loadout': loadout.name})),
                ),
              ],
              FilledButton.icon(
                // Apply can't start then either, so pressing it would do nothing.
                onPressed: changes && !blocked
                    ? () => unawaited(applyLoadout(context, ProviderScope.containerOf(context, listen: false), loadout))
                    : null,
                icon: const Icon(Icons.check_rounded),
                label: Text(loc.t('loadouts.apply')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// The ⋯ menu under [button]: Rename, Duplicate and Delete.
  void _openMenu(BuildContext button) {
    final loc = button.loc;
    final box = button.findRenderObject()! as RenderBox;
    unawaited(
      showZenithMenu(
        button,
        title: loadout.name,
        anchor: box.localToGlobal(Offset.zero) & box.size,
        items: [
          ZenithMenuEntry(
            label: loc.t('loadouts.menu_rename'),
            icon: Icons.edit_outlined,
            onSelected: () => unawaited(showRenameLoadout(button, loadout)),
          ),
          ZenithMenuEntry(
            label: loc.t('loadouts.menu_duplicate'),
            icon: Icons.copy_rounded,
            onSelected: () => unawaited(showDuplicateLoadout(button, loadout)),
          ),
          const ZenithMenuSeparator(),
          ZenithMenuEntry(
            label: loc.t('loadouts.menu_delete'),
            icon: Icons.delete_outline_rounded,
            danger: true,
            onSelected: () => unawaited(confirmDeleteLoadout(button, loadout)),
          ),
        ],
      ),
    );
  }

  /// "Applying turns 5 mods on and 9 off. 8 characters change.", the counts in bold, or the line for nothing to change.
  static List<InlineSpan> _summary(
    AppLocalizations loc,
    ZenithPalette palette,
    ({int on, int off, int characters}) counts,
  ) {
    if (counts.on + counts.off == 0) return [TextSpan(text: loc.t('loadouts.matches'))];
    final bold = TextStyle(color: palette.text, fontWeight: FontWeight.w700);
    final characters = loc.plural('loadouts.characters_change', counts.characters, params: {'count': '${counts.characters}'});
    final key = counts.on == 0
        ? 'loadouts.turns_off_only'
        : counts.off == 0
            ? 'loadouts.turns_on_only'
            : 'loadouts.turns_both';
    final off = loc.plural(counts.on == 0 ? 'loadouts.mods_off' : 'loadouts.off', counts.off, params: {'count': '${counts.off}'});
    return placeholderSentence(loc.t(key, params: {'characters': characters}), {
      'on': TextSpan(text: loc.plural('loadouts.mods_on', counts.on, params: {'count': '${counts.on}'}), style: bold),
      'off': TextSpan(text: off, style: bold),
    });
  }
}

/// How to change a loadout, since the page itself doesn't edit one.
class _Hint extends StatelessWidget {
  const _Hint({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final loc = context.loc;
    final bold = TextStyle(color: palette.text, fontWeight: FontWeight.w600);
    return Container(
      margin: const EdgeInsets.fromLTRB(loadoutPagePadding, 14, loadoutPagePadding, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: palette.field,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.divider),
      ),
      child: Row(
        spacing: 10,
        children: [
          Icon(Icons.info_outline_rounded, size: 16, color: palette.accent),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: placeholderSentence(loc.t('loadouts.hint', params: {'loadout': name}), {
                  'apply': TextSpan(text: loc.t('loadouts.hint_apply'), style: bold),
                  'save': TextSpan(text: loc.t('loadouts.hint_save', params: {'loadout': name}), style: bold),
                  'add': TextSpan(text: loc.t('loadouts.hint_add'), style: bold),
                }),
              ),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text2),
            ),
          ),
        ],
      ),
    );
  }
}

/// Takes [groupId], an agent's members included, out of [loadout], and raises a Note whose Undo puts it back (`docs/loadouts.md` §6).
/// Reads the app's container, so the Undo still works once the page is gone.
Future<void> takeOutOfLoadout(BuildContext context, Loadout loadout, String groupId) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final loc = context.loc;
  final notify = context.notify;
  final character = libraryGroupName(groupId, loc);
  final (:result, :undoToken) =
      await container.read(loadoutsProvider.notifier).removeGroup(loadout.id, groupId, container.read(ordinaryModsProvider));
  if (result != LoadoutWriteResult.saved) {
    notify.error(
      loc.t('loadouts.take_out_failed_title', params: {'character': character}),
      body: loadout.name,
      characterId: groupId,
    );
    return;
  }
  if (undoToken == null) return;
  raiseUndoCard(
    container,
    notify,
    loc,
    loadout,
    undoToken,
    title: loc.t('loadouts.taken_out_title', params: {'loadout': loadout.name}),
    body: character,
    undoFailedTitle: loc.t('loadouts.undo_failed_title', params: {'character': character}),
    characterId: groupId,
  );
}

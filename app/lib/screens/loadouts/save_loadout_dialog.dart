import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/loadout.dart';
import '../../services/loadout_store.dart' show LoadoutsRead;
import '../../utils/addon_providers.dart';
import '../../utils/loadout_plan.dart';
import '../../utils/member_names.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../components/character_tile.dart';
import '../components/zenith_dialog.dart';
import 'loadout_name_dialog.dart';
import 'loadout_rows.dart';
import 'loadout_undo.dart';

/// Opens the save window: what is on goes into [into], or into a new loadout named in the window when [into] is null.
/// It shows per character what enters and leaves the loadout before anything is written, and saving never changes the game (`docs/loadouts.md` §4).
Future<void> showSaveLoadout(BuildContext context, {Loadout? into}) =>
    showDialog<void>(context: context, builder: (_) => SaveLoadoutDialog(into: into));

/// The save window. It writes through the app's container and reports from there, so the report doesn't hang on the window.
class SaveLoadoutDialog extends ConsumerStatefulWidget {
  const SaveLoadoutDialog({super.key, this.into});

  /// The loadout saved into, or null for a new one.
  final Loadout? into;

  @override
  ConsumerState<SaveLoadoutDialog> createState() => _SaveLoadoutDialogState();
}

class _SaveLoadoutDialogState extends ConsumerState<SaveLoadoutDialog> with LoadoutNameWrite {
  final TextEditingController _name = TextEditingController();

  /// Set once the window pops itself because its loadout is gone, so nothing pops it a second time.
  bool _closing = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _ready => !busy && !_closing && (widget.into != null || _name.text.trim().isNotEmpty);

  /// The loadout saved into as [read] stores it now, so a rename or a set changed while the window is open shows; null for a new one.
  /// One no longer stored reads as the window was opened with, until the window closes.
  Loadout? _into(AsyncValue<LoadoutsRead> read) {
    final opened = widget.into;
    if (opened == null) return null;
    return storedLoadout(read, opened.id) ?? opened;
  }

  /// Closes the window when [read] no longer stores the loadout saved into; a running save reports that itself.
  void _closeIfGone(AsyncValue<LoadoutsRead> read) {
    final opened = widget.into;
    if (opened == null || busy || _closing) return;
    final stored = storedLoadouts(read);
    if (stored == null || stored.any((l) => l.id == opened.id)) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  Future<void> _save() async {
    if (!_ready) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final loc = context.loc;
    final notify = context.notify;
    setState(() => busy = true);
    // A mod mid-write counts as it will be when its write ends, as the window shows it.
    final entries = captureWhatsOn(container.read(ordinaryModsProvider), onAfterWrite: (mod) => onAfterWrite(container, mod));
    final notifier = container.read(loadoutsProvider.notifier);
    final LoadoutWriteResult result;
    if (_into(container.read(loadoutsProvider)) case final into?) {
      final saved = await notifier.saveInto(into.id, entries);
      result = saved.result;
      reportLoadoutWriteFailure(notify, result, title: loc.t('loadouts.save_failed_title'), body: into.name);
      if (saved.undoToken case final token?) {
        raiseUndoCard(
          container,
          notify,
          loc,
          into,
          token,
          title: loc.t('loadouts.saved_into_title'),
          body: into.name,
          undoFailedTitle: loc.t('loadouts.save_undo_failed_title'),
        );
      }
    } else {
      final name = _name.text.trim();
      final created = await notifier.create(name, entries);
      result = created.result;
      reportLoadoutWriteFailure(notify, result, title: loc.t('loadouts.save_failed_title'), body: name);
      // The new loadout is shown, which is all creating says.
      if (created.id case final id?) container.read(selectedLoadoutProvider.notifier).state = id;
    }
    if (!mounted || keptOpenForName(result)) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    ref.listen(loadoutsProvider, (_, next) => _closeIfGone(next));
    final into = _into(ref.watch(loadoutsProvider));
    final container = ProviderScope.containerOf(context, listen: false);
    final library = ref.watch(ordinaryModsProvider);
    // A write ending changes what a mod mid-write counts as.
    ref.watch(modWritesInProgressProvider);
    bool on(ModInfo mod) => onAfterWrite(container, mod);
    final captured = captureWhatsOn(library, onAfterWrite: on);
    final leftOut = notCapturable(library, onAfterWrite: on);
    final addonUids = knownAddons(ref.watch(addonsProvider)).uids;
    final diff = diffSave(into == null ? null : withoutAddons(into, addonUids), captured, library);

    return ZenithDialog.sectioned(
      width: 620,
      title: into == null
          ? loc.t('loadouts.save_new_title')
          : loc.t('loadouts.save_into_title', params: {'loadout': into.name}),
      subtitle: into == null
          ? loc.t('loadouts.save_new_sub')
          : loc.t('loadouts.save_into_sub', params: {'loadout': into.name}),
      titleStyle: ZenithType.of(context).panelTitle,
      closeButton: false,
      headerPadding: const EdgeInsets.fromLTRB(24, 22, 24, 6),
      bodyPadding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
      footerPadding: const EdgeInsets.fromLTRB(24, 18, 24, 20),
      footerDivider: false,
      busy: busy,
      onSubmit: _ready ? _save : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (into == null)
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 18),
              child: LoadoutNameField(
                controller: _name,
                taken: nameTaken,
                onChanged: () => setState(() => nameTaken = false),
              ),
            ),
          _SectionHeader(into: into),
          for (final change in diff.changed)
            _SaveRow(
              key: ValueKey('save_row_${change.groupId}'),
              groupId: change.groupId,
              savedIn: change.savedIn,
              leftOut: change.leftOut,
            ),
          _Notes(into: into, diff: diff, leftOut: leftOut),
        ],
      ),
      actions: [
        TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: Text(loc.t('mods.dialog.cancel'))),
        FilledButton(
          onPressed: _ready ? _save : null,
          child: Text(
            into == null
                ? loc.t('loadouts.save_new_confirm')
                : loc.t('loadouts.save_into_confirm', params: {'loadout': into.name}),
          ),
        ),
      ],
    );
  }
}

/// "Changes to Summer", or "In the new loadout", with the key to the chips.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.into});

  final Loadout? into;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final loc = context.loc;
    final into = this.into;
    final label = into == null
        ? loc.t('loadouts.save_section_new')
        : loc.t('loadouts.save_section_into', params: {'loadout': into.name});
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 8),
      child: Row(
        children: [
          Expanded(child: Text(label.toUpperCase(), style: ZenithType.of(context).caps.copyWith(color: palette.text3))),
          Semantics(
            container: true,
            label: loc.t('loadouts.save_legend_label'),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 14,
              children: [
                LoadoutChip(kind: LoadoutChipKind.turnsOn, label: loc.t('loadouts.saved_in'), legend: true),
                // A new loadout has nothing to leave out.
                if (into != null) LoadoutChip(kind: LoadoutChipKind.turnsOff, label: loc.t('loadouts.left_out'), legend: true),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One character's or category's line in the save window: the mods saved in, then the ones left out.
class _SaveRow extends StatelessWidget {
  const _SaveRow({super.key, required this.groupId, required this.savedIn, required this.leftOut});

  final String groupId;
  final List<ModInfo> savedIn;

  /// Each entry that leaves, with the library mod that stands for it, whose name and filing it shows; the entry's own only when no mod has its uid.
  final List<({LoadoutEntry entry, ModInfo? mod})> leftOut;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final loc = context.loc;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: palette.divider))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          SizedBox(
            width: 170,
            child: Row(
              spacing: 10,
              children: [
                CharacterTile(groupId: groupId, size: 26, radius: 7, initialsStyle: ZenithType.of(context).initialsCompact),
                Expanded(
                  child: Text(
                    libraryGroupName(groupId, loc),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: palette.text, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Container(
              constraints: const BoxConstraints(minHeight: 26),
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final mod in savedIn)
                    LoadoutChip(
                      kind: LoadoutChipKind.turnsOn,
                      label: mod.name,
                      forWho: _forWho(loc, mod.characterId, mod.characterMember),
                      semanticLabel: loc.t('loadouts.chip_saved_in', params: {'mod': mod.name}),
                    ),
                  for (final (:entry, :mod) in leftOut)
                    LoadoutChip(
                      kind: LoadoutChipKind.turnsOff,
                      label: mod?.name ?? entry.name,
                      forWho: mod == null
                          ? _forWho(loc, entry.characterId, entry.characterMember)
                          : _forWho(loc, mod.characterId, mod.characterMember),
                      semanticLabel: loc.t('loadouts.chip_left_out', params: {'mod': mod?.name ?? entry.name}),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Who of an agent with members a mod filed under [characterId] and [member] is for, or null for a group without members.
  static String? _forWho(AppLocalizations loc, String characterId, String? member) {
    final who = filingParts(loc, characterId, member).member;
    return who.isEmpty ? null : who;
  }
}

/// The lines under the rows: the characters that already match, or that nothing changes, and the mods a save leaves out.
class _Notes extends StatelessWidget {
  const _Notes({required this.into, required this.diff, required this.leftOut});

  final Loadout? into;
  final LoadoutSaveDiff diff;
  final List<ModInfo> leftOut;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final loc = context.loc;
    final into = this.into;
    final noId = [for (final mod in leftOut) if (mod.uid == null) mod.name];
    final copies = [for (final mod in leftOut) if (mod.uid != null) mod.name];
    // Mods that are on but can't be saved are named below, so "already holds what's on" or "nothing is on" would contradict them.
    final lines = [
      if (diff.changed.isEmpty && leftOut.isEmpty && into != null)
        loc.t('loadouts.save_nothing_changes', params: {'loadout': into.name})
      else if (diff.changed.isEmpty && leftOut.isEmpty)
        loc.t('loadouts.save_nothing_on')
      else if (into != null && diff.changed.isNotEmpty && diff.unchanged > 0)
        loc.plural('loadouts.save_same', diff.unchanged, params: {'count': '${diff.unchanged}', 'loadout': into.name}),
      if (noId.isNotEmpty) loc.t('loadouts.left_out_no_id', params: {'mods': namesList(loc, noId)}),
      if (copies.isNotEmpty) loc.t('loadouts.left_out_copy', params: {'mods': namesList(loc, copies)}),
    ];
    if (lines.isEmpty) return const SizedBox.shrink();
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text3);
    return Container(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: palette.divider))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [for (final line in lines) Text(line, style: style)],
      ),
    );
  }
}

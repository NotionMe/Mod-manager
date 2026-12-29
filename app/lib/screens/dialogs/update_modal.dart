import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gamebanana.dart';
import '../../models/mod_download.dart';
import '../../services/log/logger.dart';
import '../../services/origin_write.dart';
import '../../services/update_apply/update_space.dart';
import '../../services/update_check.dart';
import '../../utils/byte_format.dart';
import '../../utils/member_names.dart' show modCharacterName;
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../components/mod_thumb.dart';
import '../components/update_file_rows.dart';
import '../components/update_press.dart';
import '../components/zenith_controls.dart';
import '../components/zenith_dialog.dart';
import 'mod_update_parts.dart' show OpenOnGameBananaButton;

final Logger _log = Logger('update');

/// Every mod with a newer file in one list: a file to pick for each, and Ignore for the ones to leave. Resolves to the
/// picks, or null when the user left without pressing Update. Nothing is written by this dialog but the ignores, which
/// are written at once and are undone by Undo here or on the mod's History tab, never by leaving.
///
/// A mod already in an update run is not listed, so a press while a run is going adds only the others.
/// Opens nothing, and resolves to null, while the list is already open.
///
/// [writer] is the seam the ignore writes through, for tests only.
Future<List<UpdatePick>?> showUpdateModal(BuildContext context, {OriginWriter? writer}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final open = container.read(updateModalOpenProvider.notifier);
  if (open.state) return null;
  open.state = true;
  try {
    return await showDialog<List<UpdatePick>>(context: context, builder: (_) => UpdateModal(writer: writer));
  } finally {
    open.state = false;
  }
}

class UpdateModal extends ConsumerStatefulWidget {
  const UpdateModal({super.key, this.writer});

  final OriginWriter? writer;

  @override
  ConsumerState<UpdateModal> createState() => _UpdateModalState();
}

/// A mod's verdict as it stood when the dialog opened.
class _Entry {
  const _Entry(this.mod, this.check);

  final ModInfo mod;
  final UpdateCheck check;

  String get id => mod.id;
}

class _UpdateModalState extends ConsumerState<UpdateModal> {
  /// **A snapshot, not a watch.** An ignore turns the verdict into "no update", and a card built from the live
  /// verdicts would vanish before Undo could be pressed.
  late final List<_Entry> _entries = [for (final (mod, check) in ref.read(modsToUpdateProvider)) _Entry(mod, check)];

  /// The file picked for each mod, by folder id and file id. A mod with exactly one newer file starts picked; with
  /// several, nothing is, since which variant is wanted is the user's to say.
  late final Map<String, int> _picked = {
    for (final entry in _entries)
      if (entry.check.newerFiles.length == 1) entry.id: entry.check.newerFiles.single.idRow,
  };

  /// What an ignore dismissed, by folder id: the layers Undo takes back. Present while the card is collapsed.
  final Map<String, Set<DownloadKey>> _ignored = {};

  /// Folders with an ignore or an undo of this dialog's still being written.
  final Set<String> _working = {};

  /// The free space and the listed folders' sizes, read once as the list opens; null until read, and the footer warns of nothing until then.
  UpdateSpaceReading? _space;

  AppLocalizations get loc => context.loc;

  @override
  void initState() {
    super.initState();
    unawaited(_readSpace());
  }

  Future<void> _readSpace() async {
    try {
      final reading = await ref.read(updateSpaceProbeProvider)([for (final entry in _entries) entry.id]);
      if (mounted) setState(() => _space = reading);
    } catch (error) {
      _log.warning('free space for the update list not read', error: error);
    }
  }

  /// The space warning's figures for the picks as they stand, or null when they fit or nothing is known.
  ({int needed, int free})? _shortfall() {
    final space = _space;
    if (space == null) return null;
    return updateSpaceShortfall(space, [
      for (final entry in _entries)
        if (!_ignored.containsKey(entry.id))
          if (_picked[entry.id] case final fileId?)
            (
              modId: entry.id,
              fileId: fileId,
              fileBytes: entry.check.newerFiles.where((file) => file.idRow == fileId).firstOrNull?.filesize ?? 0,
            ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = ZenithPalette.of(context);
    final library = {for (final mod in ref.watch(modsProvider)) mod.id: mod};
    final writing = ref.watch(modWritesInProgressProvider);
    final count = _entries.where((e) => !_ignored.containsKey(e.id) && _picked.containsKey(e.id)).length;
    final shortfall = _shortfall();

    return ZenithDialog.sectioned(
      width: 760,
      headerPadding: const EdgeInsets.fromLTRB(24, 20, 24, 14),
      bodyPadding: const EdgeInsets.fromLTRB(24, 4, 24, 18),
      title: loc.plural('mods.update_bulk.title', _entries.length, params: {'count': '${_entries.length}'}),
      subtitleWidget: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: Text(loc.t('mods.update_bulk.intro'), style: text.bodyMedium?.copyWith(color: palette.text2)),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          for (final entry in _entries)
            _ModCard(
              key: ValueKey(entry.id),
              entry: entry,
              mod: library[entry.id] ?? entry.mod,
              picked: _picked[entry.id],
              ignored: _ignored.containsKey(entry.id),
              busy: _working.contains(entry.id) || writing.contains(entry.id),
              onPick: (file) => setState(() => _picked[entry.id] = file.idRow),
              onIgnore: () => unawaited(_ignore(entry)),
              onUndo: () => unawaited(_undo(entry)),
            ),
          Text(loc.t('mods.update_bulk.footnote'), style: text.bodySmall?.copyWith(color: palette.text3)),
        ],
      ),
      footerStart: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Text(loc.t('mods.update_bulk.footer'), style: text.bodySmall?.copyWith(color: palette.text2)),
            // A warning in the amber of a notice; the button stays, since the real checks are at the unpack and the snapshot.
            if (shortfall != null)
              Text(
                loc.plural('mods.update_bulk.may_not_fit', count, params: {
                  'needed': formatBytes(shortfall.needed),
                  'free': formatBytes(shortfall.free),
                }),
                style: text.bodySmall?.copyWith(color: palette.badgeUpdate.foreground),
              ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: Text(loc.t('mods.update.later'))),
        FilledButton(
          onPressed: count == 0 ? null : () => Navigator.of(context).pop(_picks()),
          child: Text(
            count == 0
                ? loc.t('mods.update_bulk.action_none')
                : loc.plural('mods.update_bulk.action', count, params: {'count': '$count'}),
          ),
        ),
      ],
    );
  }

  /// Every listed mod has a layer to write (`installableUpdatesOf`), so a verdict with no subject is never picked.
  List<UpdatePick> _picks() => [
    for (final entry in _entries)
      if (!_ignored.containsKey(entry.id))
        if ((_picked[entry.id], entry.check.subject) case (final fileId?, final subject?))
          UpdatePick(
            modId: entry.id,
            file: entry.check.newerFiles.firstWhere((file) => file.idRow == fileId),
            subject: subject,
            published: entry.check.newerFiles,
            dismissUpTo: entry.check.dismissableUpTo,
          ),
  ];

  /// The mod as the library holds it now: a rescan after any write replaces every `ModInfo`.
  ModInfo _current(_Entry entry) {
    for (final mod in ref.read(modsProvider)) {
      if (mod.id == entry.id) return mod;
    }
    return entry.mod;
  }

  void _failed(NotificationCenter notify, AppLocalizations loc, ModInfo mod) => notify.error(
    loc.t('mods.update.dismiss_failed_title'),
    body: loc.t('mods.update.dismiss_failed', params: {'mod': mod.name}),
    characterId: mod.characterId,
  );

  /// Writes the ignore at once, as the Updates page's Ignore does, and collapses the card.
  Future<void> _ignore(_Entry entry) async {
    final notify = context.notify;
    final loc = this.loc;
    final container = ProviderScope.containerOf(context, listen: false);
    final mod = _current(entry);
    setState(() => _working.add(entry.id));
    final dismissed = await ignoreUpdate(container, mod: mod, check: entry.check, writer: widget.writer);
    if (dismissed.isEmpty) _failed(notify, loc, mod);
    if (!mounted) return;
    setState(() {
      _working.remove(entry.id);
      if (dismissed.isNotEmpty) {
        _ignored[entry.id] = dismissed;
        _picked.remove(entry.id);
      }
    });
  }

  /// Takes back every layer the ignore dismissed, then reopens the card with no file picked.
  Future<void> _undo(_Entry entry) async {
    final notify = context.notify;
    final loc = this.loc;
    final container = ProviderScope.containerOf(context, listen: false);
    final mod = _current(entry);
    final remaining = {...?_ignored[entry.id]};
    setState(() => _working.add(entry.id));
    for (final key in remaining.toList()) {
      final ok = await stopIgnoringUpdate(container, mod: _current(entry), subject: key, writer: widget.writer);
      if (ok) {
        remaining.remove(key);
      } else {
        _failed(notify, loc, mod);
        break;
      }
    }
    if (!mounted) return;
    setState(() {
      _working.remove(entry.id);
      if (remaining.isEmpty) {
        _ignored.remove(entry.id);
      } else {
        _ignored[entry.id] = remaining;
      }
    });
  }
}

/// One mod: its name and where it stands, the file it holds, and the newer ones to pick from.
class _ModCard extends StatelessWidget {
  const _ModCard({
    super.key,
    required this.entry,
    required this.mod,
    required this.picked,
    required this.ignored,
    required this.busy,
    required this.onPick,
    required this.onIgnore,
    required this.onUndo,
  });

  final _Entry entry;
  final ModInfo mod;
  final int? picked;
  final bool ignored;
  final bool busy;
  final void Function(GbFile file) onPick;
  final VoidCallback onIgnore;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final check = entry.check;
    final character = modCharacterName(mod, loc);
    final state = loc.t(mod.isActive ? 'mods.update_bulk.state_on' : 'mods.update_bulk.state_off');
    final isPatch = check.subject?.role == DownloadRole.patch;
    final guess = (check.isGuess || check.outcome == UpdateOutcome.possiblyOutdated) &&
        check.outcome != UpdateOutcome.untracked;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              spacing: 12,
              children: [
                ModThumb(mod: mod, width: 48, height: 32, radius: 6, spacing: 7),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(mod.name, style: text.bodyMedium?.copyWith(color: palette.text, fontWeight: FontWeight.w600)),
                          if (isPatch)
                            ZenithBadge(label: loc.t('mods.folder.role_patch'), tone: palette.badgeNeutral, small: true),
                        ],
                      ),
                      Text('$character · $state', style: text.bodySmall?.copyWith(color: palette.text3)),
                    ],
                  ),
                ),
                if (check.subjectModId case final id?) OpenOnGameBananaButton(id),
                if (ignored)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 2,
                    children: [
                      Text(
                        '${loc.t('mods.update_bulk.ignored')} ·',
                        style: text.bodySmall?.copyWith(color: palette.text3),
                      ),
                      TextButton(
                        key: ValueKey('undo_${entry.id}'),
                        style: smallButtonStyle(context).copyWith(foregroundColor: WidgetStatePropertyAll(palette.accent)),
                        onPressed: busy ? null : onUndo,
                        child: Text(loc.t('library.updates.undo')),
                      ),
                    ],
                  )
                else
                  TextButton.icon(
                    key: ValueKey('ignore_${entry.id}'),
                    style: smallButtonStyle(context),
                    onPressed: busy || check.dismissableUpTo == null ? null : onIgnore,
                    icon: const Icon(Icons.visibility_off_outlined, size: 16),
                    label: Text(loc.t('library.updates.ignore')),
                  ),
              ],
            ),
          ),
          if (!ignored) ...[
            if (guess)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: Text(loc.t('mods.update.guess_caveat'), style: text.bodySmall?.copyWith(color: palette.text3)),
              ),
            YouHaveStrip(
              YouHaveParts.of(loc, check, recorded: _recorded()),
              label: loc.t('mods.update.you_have'),
            ),
            FileRadioGroup(
              framed: false,
              label: loc.t('mods.update_bulk.group_label', params: {'mod': mod.name}),
              rows: [
                for (final file in check.newerFiles)
                  FileRadioRow(
                    file: file,
                    selected: file.idRow == picked,
                    verticalPadding: 9,
                    chip: _chip(context, file),
                    onTap: busy ? null : () => onPick(file),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// The layer's own record, for a mod whose installed file the check could not find.
  ModDownload? _recorded() {
    final subject = entry.check.subject;
    return subject == null ? null : mod.origin?.downloadOf(subject);
  }

  /// Why the app would suggest a file, on that file's row. It never picks it: the chip is shown only where there is a
  /// choice to make, and says nothing about whether the file is the right one.
  ZenithBadge? _chip(BuildContext context, GbFile file) {
    final check = entry.check;
    if (check.newerFiles.length < 2 || check.candidate?.idRow != file.idRow) return null;
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    return check.candidateMatchesVariant
        ? ZenithBadge(label: loc.t('mods.update.pick_variant'), tone: palette.badgeInfo, small: true)
        : ZenithBadge(label: loc.t('mods.update.pick_newest'), tone: palette.badgeNeutral, small: true);
  }
}

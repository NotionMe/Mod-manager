/// Make this a patch for…'s window (board `MakePatchModal`, `docs/applying-updates.md`, Making an installed mod a
/// patch): the mod goes into a mod the library has, or the mod it patches is installed from GameBanana underneath it.
///
/// Nothing is picked for the user in either card; each says what its answer does once a pick is complete. The window
/// writes nothing and answers what was chosen, and the press is refused while the mod or the picked mod is being
/// written or is in an update job that has not ended.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gamebanana.dart';
import '../../models/origin_enums.dart';
import '../../services/download/download_queue.dart';
import '../../services/gamebanana/file_selection.dart';
import '../../services/log/logger.dart';
import '../../services/make_patch_plan.dart';
import '../../services/patch_destination_ranking.dart';
import '../../services/patch_refusal.dart';
import '../../utils/byte_format.dart';
import '../../utils/member_names.dart' show modCharacterName;
import '../../utils/state_providers.dart';
import '../components/base_picker.dart';
import '../components/library_mod_picker.dart';
import '../components/question_parts.dart';
import '../components/zenith_controls.dart' show ZenithBadge;
import '../components/zenith_dialog.dart';

final _log = Logger('patch.make');

/// What the window was answered with. Closing it answers nothing, which is null.
sealed class MakePatchAnswer {
  const MakePatchAnswer();
}

/// Put the mod into [target], the library mod as the window read it, its uid included.
final class PutInto extends MakePatchAnswer {
  const PutInto(this.target);

  final ModInfo target;
}

/// Install [file] of the mod [modId] under the mod's own files. [page] is its record when it was read, and [name] its
/// name as far as it is known.
final class CombineWithBase extends MakePatchAnswer {
  const CombineWithBase({required this.modId, required this.file, this.page, this.name});

  final int modId;
  final GbFile file;
  final GbMod? page;
  final String? name;
}

/// What a picked library mod would take from the mod: why it can't, or how many of the mod's files would be new to it
/// and how many would go over a file it has.
typedef MakePatchTargetCheck = ({PatchRefused? refused, int added, int replacing});

/// What the window is about: [mod], whose folder holds [fileCount] files; [library], every other mod but the addons, in no order,
/// and [ranks] putting it in order; [check], run on each pick from the library.
class MakePatchQuestion {
  const MakePatchQuestion({
    required this.mod,
    required this.fileCount,
    required this.library,
    required this.check,
    this.ranks = const <DestinationRank>[],
  });

  final ModInfo mod;
  final int fileCount;
  final List<ModInfo> library;
  final List<DestinationRank> ranks;
  final Future<MakePatchTargetCheck> Function(ModInfo target) check;
}

Future<MakePatchAnswer?> showMakePatchModal(BuildContext context, MakePatchQuestion question) =>
    showDialog<MakePatchAnswer>(
      context: context,
      builder: (_) => MakePatchModal(question: question),
    );

class MakePatchModal extends ConsumerStatefulWidget {
  const MakePatchModal({super.key, required this.question});

  final MakePatchQuestion question;

  @override
  ConsumerState<MakePatchModal> createState() => _MakePatchModalState();
}

enum _Card { into, base }

class _MakePatchModalState extends ConsumerState<MakePatchModal> {
  late final LibraryPick _pick;
  late final BaseChoice _base;
  final Map<String, MakePatchTargetCheck> _checked = {};
  late _Card _card;
  var _linksAsked = false;

  MakePatchQuestion get _question => widget.question;
  ModInfo get _mod => _question.mod;
  List<ModInfo> get _others => [for (final mod in _question.library) if (mod.id != _mod.id) mod];

  @override
  void initState() {
    super.initState();
    _pick = LibraryPick(check: (target) async {
      final checked = await _question.check(target);
      _checked[target.id] = checked;
      return checked.refused;
    })
      ..addListener(_changed);
    final own = _mod.origin?.base?.fileId;
    _base = BaseChoice(heldFileIds: {?own})..addListener(_changed);
    _card = _others.isEmpty ? _Card.base : _Card.into;
    if (_card == _Card.base) _askLinks();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _pick.dispose();
    _base.dispose();
    super.dispose();
  }

  void _choose(_Card card) {
    setState(() => _card = card);
    if (card == _Card.base) _askLinks();
  }

  /// The mods the mod's own page lists as required, read once when the GameBanana card is first chosen and only for a
  /// mod with a page: they are listed first in its search, and picked by nobody.
  Future<void> _askLinks() async {
    final page = _mod.origin?.base?.modId;
    if (_linksAsked || page == null) return;
    _linksAsked = true;
    final client = ref.read(gameBananaClientProvider);
    try {
      final profile = await client.modProfile(page);
      await _base.suggest(client, [for (final requirement in profile.requirements) ?requirement.modId]);
    } catch (e) {
      // The search still finds the mod; the links only save typing.
      _log.warning('could not read the mod page for its linked mods', error: e, fields: {'mod_id': page});
    }
  }

  /// The mod, or the picked mod, while it is being written or is in an update job that has not ended.
  ModInfo? _busy() {
    final writing = ref.watch(modWritesInProgressProvider);
    final jobs = ref.watch(downloadQueueProvider);
    bool busy(ModInfo mod) => makePatchWaitsFor(mod.id, writing: writing.contains(mod.id), jobs: jobs);
    if (busy(_mod)) return _mod;
    final picked = _card == _Card.into ? _pick.picked : null;
    if (picked != null && busy(picked)) return picked;
    return null;
  }

  void _confirm() {
    final MakePatchAnswer answer = switch (_card) {
      _Card.into => PutInto(_pick.picked!),
      _Card.base => CombineWithBase(modId: _base.modId!, file: _base.file!, page: _base.record, name: _base.modName),
    };
    Navigator.of(context).pop(answer);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final busy = _busy();

    final String? status;
    final String label;
    var ready = false;
    if (busy != null) {
      status = loc.t('mods.make_patch.reason_busy', params: {'mod': busy.name});
      label = loc.t('mods.make_patch.go_disabled');
    } else {
      switch (_card) {
        case _Card.into:
          final picked = _pick.picked;
          ready = _pick.ready;
          status = switch (picked) {
            null => loc.t('mods.make_patch.status_pick_target'),
            _ when _pick.checking => loc.t('mods.make_patch.status_checking', params: {'target': picked.name}),
            _ when _pick.refused != null => loc.t('mods.make_patch.status_refused'),
            _ => null,
          };
          label = ready
              ? loc.t('mods.make_patch.go_into', params: {'target': picked!.name})
              : loc.t('mods.make_patch.go_disabled');
        case _Card.base:
          ready = _base.ready;
          final size = _base.file?.filesize;
          status = switch (_base.modId) {
            null => loc.t('mods.base_picker.status_find'),
            final id when _base.file == null =>
              loc.t('mods.base_picker.status_pick_file', params: {'mod': _base.modName ?? '#$id'}),
            _ when size != null && size > 0 =>
              loc.t('mods.make_patch.status_download_size', params: {'size': formatBytes(size)}),
            _ => loc.t('mods.make_patch.status_download'),
          };
          label = loc.t(ready ? 'mods.make_patch.go_base' : 'mods.make_patch.go_disabled');
      }
    }

    return ZenithDialog.sectioned(
      width: 720,
      title: loc.t('mods.make_patch.title', params: {'mod': _mod.name}),
      leading: QuestionTile(mod: _mod),
      subtitleWidget: _subtitle(context),
      closeAlignsStart: false,
      headerPadding: const EdgeInsets.fromLTRB(24, 20, 24, 14),
      footerStart: status == null
          ? null
          : Text(status, key: const ValueKey('make-patch-status'), style: text.bodySmall?.copyWith(color: palette.text2)),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(loc.t('mods.dialog.cancel'))),
        FilledButton(
          key: const ValueKey('make-patch-go'),
          onPressed: ready && busy == null ? _confirm : null,
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(loc.t('mods.make_patch.intro'), style: text.bodyMedium?.copyWith(color: palette.textProse)),
          ChoiceGroup(
            label: loc.t('mods.make_patch.title', params: {'mod': _mod.name}),
            spacing: 12,
            children: [_intoCard(context), _baseCard(context)],
          ),
        ],
      ),
    );
  }

  /// "{character} · {n files} · on", and whether the mod is followed on GameBanana: the board's info badge for a mod
  /// with a page that is not Local, otherwise Local or Not tracked.
  Widget _subtitle(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final origin = _mod.origin;
    final count = _question.fileCount;
    final badge = tracksAsLayer(origin)
        ? ZenithBadge(
            key: const ValueKey('make-patch-badge'), label: loc.t('mods.make_patch.badge_tracked'), tone: palette.badgeInfo)
        : ZenithBadge(
            key: const ValueKey('make-patch-badge'),
            label: loc.t(origin?.tracking == OriginTracking.off ? 'library.card.local' : 'library.card.not_tracked'),
            tone: palette.badgeNeutral,
          );
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          [
            modCharacterName(_mod, loc),
            loc.plural('mods.make_patch.files', count, params: {'count': '$count'}),
            loc.t(_mod.isActive ? 'mods.make_patch.state_on' : 'mods.make_patch.state_off'),
          ].join(' · '),
          style: text.bodySmall?.copyWith(color: palette.text3),
        ),
        badge,
      ],
    );
  }

  Widget _intoCard(BuildContext context) {
    final loc = context.loc;
    final others = _others;
    final own = _mod.origin?.base;
    final picked = _pick.ready ? _pick.picked : null;
    return ChoiceCard(
      key: const ValueKey('make-patch-into'),
      selected: _card == _Card.into,
      title: loc.t('mods.make_patch.into'),
      description: others.isEmpty
          ? loc.t('mods.make_patch.into_none')
          : loc.t('mods.make_patch.into_desc', params: {'mod': _mod.name}),
      onTap: others.isEmpty ? null : () => _choose(_Card.into),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          LibraryModPicker(
            pick: _pick,
            library: others,
            patchName: _mod.name,
            ranks: _question.ranks,
            characterId: _mod.characterId,
            author: _mod.author,
            // Greys a mod already holding this mod's own file, and notes one holding a patch from its page.
            patchModId: own?.modId,
            patchFileId: own?.fileId,
          ),
          if (picked != null) _WhatHappens(lines: _intoLines(loc, picked)),
        ],
      ),
    );
  }

  List<String> _intoLines(AppLocalizations loc, ModInfo target) {
    final mod = _mod;
    final checked = _checked[target.id];
    final parts = [
      if ((checked?.added ?? 0) > 0)
        loc.plural('mods.make_patch.a_new', checked!.added, params: {'count': '${checked.added}'}),
      if ((checked?.replacing ?? 0) > 0)
        loc.plural('mods.make_patch.a_replacing', checked!.replacing, params: {'count': '${checked.replacing}'}),
    ];
    final names = {'mod': mod.name, 'target': target.name};
    final history = target.origin?.tracking == OriginTracking.off
        ? 'mods.make_patch.a_history_target_local'
        : tracksAsLayer(mod.origin)
            ? 'mods.make_patch.a_history'
            : 'mods.make_patch.a_history_untracked';
    final stays = target.isActive
        ? 'mods.make_patch.a_stays_on'
        : mod.isActive
            ? 'mods.make_patch.a_stays_off_was_on'
            : 'mods.make_patch.a_stays_off';
    return [
      loc.t('mods.make_patch.a_snapshot', params: names),
      [
        if (parts.isNotEmpty) loc.t('mods.make_patch.a_files', params: {...names, 'parts': parts.join(', ')}),
        loc.t('mods.make_patch.a_kept'),
      ].join(' '),
      [
        loc.t(mod.isActive ? 'mods.make_patch.a_trash_on' : 'mods.make_patch.a_trash_off', params: names),
        loc.t(history, params: names),
      ].join(' '),
      loc.t(stays, params: names),
    ];
  }

  Widget _baseCard(BuildContext context) {
    final loc = context.loc;
    return ChoiceCard(
      key: const ValueKey('make-patch-base'),
      selected: _card == _Card.base,
      title: loc.t('mods.make_patch.base'),
      description: loc.t('mods.make_patch.base_desc', params: {'mod': _mod.name}),
      onTap: () => _choose(_Card.base),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          BasePicker(choice: _base, linkedFrom: _mod.name),
          if (_base.ready) _WhatHappens(lines: _baseLines(loc)),
        ],
      ),
    );
  }

  List<String> _baseLines(AppLocalizations loc) {
    final mod = _mod;
    final origin = mod.origin;
    final file = _base.file!;
    final names = {
      'mod': mod.name,
      'base': _base.modName ?? '#${_base.modId}',
      'file': file.file ?? fileDisplayName(file),
    };
    final becomes = origin?.tracking == OriginTracking.off
        ? 'mods.make_patch.b_becomes_local'
        : origin?.base?.modId != null
            ? 'mods.make_patch.b_becomes'
            : 'mods.make_patch.b_becomes_untracked';
    return [
      loc.t('mods.make_patch.b_snapshot', params: names),
      loc.t('mods.make_patch.b_download', params: names),
      loc.t(becomes, params: names),
      loc.t(mod.isActive ? 'mods.make_patch.b_stays_on' : 'mods.make_patch.b_stays_off'),
    ];
  }
}

/// "What happens" and its numbered steps (the board's `.what`).
class _WhatHappens extends StatelessWidget {
  const _WhatHappens({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    return Container(
      key: const ValueKey('make-patch-what'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: palette.ground,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 9,
        children: [
          Text(
            loc.t('mods.make_patch.what_happens').toUpperCase(),
            style: ZenithType.of(context).caps.copyWith(color: palette.text3),
          ),
          for (final (index, line) in lines.indexed)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                NumberBox(number: index + 1, size: 20),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Text(line, style: text.bodySmall?.copyWith(color: palette.textProse)),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

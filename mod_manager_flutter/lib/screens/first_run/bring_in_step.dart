import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../services/bring_in.dart';
import '../../utils/byte_format.dart';
import '../../utils/home_relative.dart';
import '../../utils/zzz_characters.dart';
import '../components/character_tile.dart';
import '../components/progress_track.dart';
import '../components/question_parts.dart';
import '../components/settings/settings_widgets.dart';
import '../components/zenith_controls.dart';
import '../shell/keycap.dart' show placeholderSentence;
import 'first_run_flow.dart';
import 'first_run_frame.dart';

/// Bring in mods you already have, the `OnboardingImport` board: the folders in ZZMI's Mods folder to pick, the moves,
/// All set, and Nothing to bring in (`docs/first-run.md` §6).
class BringInStep extends StatefulWidget {
  const BringInStep({
    super.key,
    required this.model,
    required this.step,
    required this.total,
    required this.library,
    required this.zzmi,
    required this.home,
    required this.launching,
    required this.onBack,
    required this.onBringIn,
    required this.onFinish,
  });

  final BringInModel model;
  final int step;
  final int total;
  final String library;
  final String zzmi;
  final String? home;

  /// All set's Launching row, or null where the game isn't started through Wine.
  final String? launching;
  final VoidCallback onBack;
  final VoidCallback onBringIn;

  /// Skip, Finish and Open my library.
  final VoidCallback onFinish;

  @override
  State<BringInStep> createState() => _BringInStepState();
}

class _BringInStepState extends State<BringInStep> {
  @override
  void initState() {
    super.initState();
    widget.model.open();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.model,
      builder: (context, _) {
        final model = widget.model;
        return switch (model.phase) {
          BringInPhase.listing => _listing(context),
          BringInPhase.listFailed => _listFailed(context, model),
          BringInPhase.picking when model.candidates.isEmpty => _nothing(context),
          BringInPhase.picking => _picking(context, model),
          BringInPhase.moving => _moving(context, model),
          BringInPhase.done => _allSet(context, model),
        };
      },
    );
  }

  /// Skip, which finishes first run with the Mods folder as it is.
  Widget _skip(BuildContext context) => TextButton(
    style: firstRunButtonStyle(),
    onPressed: widget.onFinish,
    child: Text(context.loc.t('first_run.bring_in.skip')),
  );

  Widget _listing(BuildContext context) {
    final loc = context.loc;
    return FirstRunPage(
      step: widget.step,
      total: widget.total,
      title: loc.t('first_run.bring_in.title'),
      body: [FirstRunWorking(loc.t('first_run.bring_in.listing'))],
      footer: FirstRunFooter(onBack: widget.onBack, skip: _skip(context), onContinue: null),
    );
  }

  /// The Mods folder couldn't be listed: Try again, or finish with it as it is.
  Widget _listFailed(BuildContext context, BringInModel model) {
    final loc = context.loc;
    return FirstRunPage(
      step: widget.step,
      total: widget.total,
      title: loc.t('first_run.bring_in.title'),
      lead: loc.t('first_run.bring_in.list_failed'),
      body: [
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            style: smallButtonStyle(context),
            onPressed: model.open,
            icon: const Icon(Icons.sync_rounded),
            label: Text(loc.t('first_run.bring_in.try_again')),
          ),
        ),
      ],
      footer: FirstRunFooter(
        onBack: widget.onBack,
        continueLabel: loc.t('first_run.finish'),
        onContinue: widget.onFinish,
      ),
    );
  }

  Widget _nothing(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    return FirstRunPage(
      step: widget.step,
      total: widget.total,
      top: 40,
      title: loc.t('first_run.bring_in.empty_title'),
      lead: loc.t('first_run.bring_in.empty_lead'),
      body: [
        DashedBox.outline(
          color: palette.fieldBorder,
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Row(
              spacing: 16,
              children: [
                DashedBox.outline(
                  color: palette.edge,
                  child: SizedBox.square(
                    dimension: 48,
                    child: Icon(Icons.folder_outlined, size: 22, color: palette.faint),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(
                        loc.t('first_run.bring_in.ways_title'),
                        style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text),
                      ),
                      Text(loc.t('first_run.bring_in.ways_body'), style: text.bodySmall?.copyWith(color: palette.text2)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
      footer: FirstRunFooter(
        onBack: widget.onBack,
        continueLabel: loc.t('first_run.finish'),
        onContinue: widget.onFinish,
      ),
    );
  }

  Widget _picking(BuildContext context, BringInModel model) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final total = model.candidates.length;
    final picked = model.pickedCount;
    final bytes = model.pickedBytes;
    return FirstRunPage(
      step: widget.step,
      total: widget.total,
      top: 40,
      gap: 16,
      title: loc.t('first_run.bring_in.title'),
      lead: loc.plural('first_run.bring_in.lead', total, params: {'count': '$total'}),
      body: [
        Row(
          spacing: 12,
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: loc.t('first_run.bring_in.picked_of', params: {'picked': '$picked', 'total': '$total'}),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    TextSpan(text: ' ${loc.t('first_run.bring_in.picked')}'),
                    if (bytes != null) TextSpan(text: ' · ${formatBytes(bytes)}'),
                  ],
                ),
                style: text.bodySmall?.copyWith(color: palette.textProse),
              ),
            ),
            TextButton(
              style: smallButtonStyle(context),
              onPressed: model.toggleAll,
              child: Text(loc.t(model.allTicked ? 'first_run.bring_in.untick_all' : 'first_run.bring_in.tick_all')),
            ),
          ],
        ),
        Semantics(
          container: true,
          label: loc.t('first_run.bring_in.group_label'),
          child: _GroupGrid(
            groups: [
              for (final group in model.groups)
                _GroupCard(
                  characterId: group.characterId,
                  subtitle: group.characterId == null
                      ? loc.t('first_run.bring_in.unknown_sub')
                      : loc.plural('first_run.bring_in.mods', group.candidates.length, params: {
                          'count': '${group.candidates.length}',
                        }),
                  rows: [
                    for (final candidate in group.candidates)
                      _PickRow(
                        candidate: candidate,
                        ticked: model.isTicked(candidate),
                        size: model.sizeOf(candidate),
                        onTap: () => model.toggle(candidate),
                      ),
                  ],
                ),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            _Note(icon: Icons.verified_user_outlined, text: loc.t('first_run.bring_in.note_move')),
            _Note(icon: Icons.info_outline_rounded, text: loc.t('first_run.bring_in.note_untick'), grey: true),
          ],
        ),
      ],
      footer: FirstRunFooter(
        onBack: widget.onBack,
        skip: _skip(context),
        continueLabel: loc.plural('first_run.bring_in.bring', picked, params: {'count': '$picked'}),
        onContinue: picked == 0 ? null : widget.onBringIn,
      ),
    );
  }

  Widget _moving(BuildContext context, BringInModel model) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final moving = model.moving;
    final total = moving.length;
    final current = model.current;
    final ticked = {for (final candidate in moving) candidate.path};
    final Widget doing;
    if (current == null) {
      doing = const SizedBox.shrink();
    } else {
      final character = current.character?.characterId;
      doing = Text.rich(
        TextSpan(
          children: placeholderSentence(
            loc.t(
              character == null ? 'first_run.bring_in.moving' : 'first_run.bring_in.moving_for',
              params: {if (character != null) 'character': libraryGroupName(character, loc)},
            ),
            {'mod': TextSpan(text: current.libraryName, style: const TextStyle(fontWeight: FontWeight.w600))},
          ),
        ),
        style: text.bodySmall?.copyWith(color: palette.textProse),
      );
    }
    final number = total == 0 ? 0 : (model.done + 1).clamp(1, total);
    return FirstRunPage(
      step: widget.step,
      total: widget.total,
      top: 40,
      gap: 18,
      title: loc.t('first_run.bring_in.moving_title'),
      body: [
        Semantics(
          label: loc.t('first_run.bring_in.moving_label'),
          value: '${model.done} / $total',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Row(
                spacing: 12,
                children: [
                  Expanded(child: doing),
                  Text(
                    loc.t('first_run.bring_in.moving_count', params: {'done': '$number', 'total': '$total'}),
                    style: ZenithType.of(context).mono.copyWith(color: palette.text3),
                  ),
                ],
              ),
              ProgressTrack(value: total == 0 ? 0 : (model.done + .5).clamp(0, total) / total, height: 8),
            ],
          ),
        ),
        ExcludeSemantics(
          child: _GroupGrid(
            groups: [
              for (final group in model.groups)
                if (group.candidates.any((c) => ticked.contains(c.path)))
                  _GroupCard(
                    characterId: group.characterId,
                    rows: [
                      for (final candidate in group.candidates)
                        if (ticked.contains(candidate.path))
                          _ProgressRow(
                            candidate: candidate,
                            now: identical(candidate, current),
                            outcome: model.outcomeOf(candidate),
                          ),
                    ],
                  ),
            ],
          ),
        ),
        _Note(icon: Icons.verified_user_outlined, text: loc.t('first_run.bring_in.moving_note')),
      ],
      footer: FirstRunFooter(
        onBack: null,
        skip: TextButton(
          style: firstRunButtonStyle(),
          onPressed: model.stopping ? null : model.stop,
          child: Text(loc.t('first_run.bring_in.stop')),
        ),
        primaryIcon: false,
        continueLabel: loc.t('first_run.bring_in.working'),
        onContinue: null,
      ),
    );
  }

  Widget _allSet(BuildContext context, BringInModel model) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final result = model.result;
    final moved = result.where((o) => o.moved).toList();
    final on = result.where((o) => o.status == BringInStatus.movedOn).length;
    final lead = moved.isEmpty
        ? loc.t('first_run.bring_in.done_none')
        : loc.plural('first_run.bring_in.done_lead', moved.length, params: {'count': '${moved.length}', 'on': '$on'});

    final perCharacter = <String?, int>{};
    for (final outcome in moved) {
      final id = outcome.candidate.character?.characterId;
      final key = id != null && characterById(id) != null ? id : null;
      perCharacter.update(key, (n) => n + 1, ifAbsent: () => 1);
    }
    final ids = perCharacter.keys.whereType<String>().toList()
      ..sort((a, b) => perCharacter[b]!.compareTo(perCharacter[a]!));

    return FirstRunPage(
      step: null,
      total: widget.total,
      top: 40,
      gap: 26,
      large: true,
      above: const _DoneRing(),
      title: loc.t('first_run.bring_in.done_title'),
      lead: lead,
      body: [
        if (result.any((o) => !o.moved || o.status == BringInStatus.enableRefused))
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              for (final outcome in result)
                if (_failureLine(loc, outcome) case final line?)
                  SettingsWarning(line, color: palette.needsPick.foreground),
            ],
          ),
        if (perCharacter.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final id in ids) _CountTile(characterId: id, count: perCharacter[id]!),
              if (perCharacter[null] case final others?) _CountTile(characterId: null, count: others),
            ],
          ),
        Container(
          decoration: BoxDecoration(
            color: palette.card,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SummaryRow(
                icon: Icons.folder_outlined,
                label: loc.t('first_run.bring_in.summary_library'),
                value: homeRelative(widget.library, home: widget.home),
              ),
              _SummaryRow(
                icon: Icons.link_rounded,
                label: loc.t('first_run.bring_in.summary_zzmi'),
                value: homeRelative(widget.zzmi, home: widget.home),
                last: widget.launching == null,
              ),
              if (widget.launching case final launching?)
                _SummaryRow(
                  icon: Icons.play_arrow_outlined,
                  label: loc.t('first_run.bring_in.summary_launching'),
                  value: launching,
                  last: true,
                ),
            ],
          ),
        ),
      ],
      footer: FirstRunFooter(
        onBack: null,
        continueLabel: loc.t('first_run.bring_in.open_library'),
        onContinue: widget.onFinish,
      ),
    );
  }
}

const Map<BringInFailure, String> _failureKeys = {
  BringInFailure.inUse: 'first_run.bring_in.stayed_in_use',
  BringInFailure.denied: 'first_run.bring_in.stayed_denied',
  BringInFailure.noSpace: 'first_run.bring_in.stayed_no_space',
  BringInFailure.holdsLinks: 'first_run.bring_in.stayed_holds_links',
  BringInFailure.gone: 'first_run.bring_in.stayed_gone',
  BringInFailure.copyFailed: 'first_run.bring_in.stayed_copy_failed',
  BringInFailure.failed: 'first_run.bring_in.stayed_failed',
  BringInFailure.copyLeft: 'first_run.bring_in.stayed_copy_left',
};

/// What All set says about a folder that wasn't brought in or is off when it was on, or null for one that went well.
String? _failureLine(AppLocalizations loc, BringInOutcome outcome) {
  final folder = outcome.candidate.name;
  return switch (outcome.status) {
    BringInStatus.movedOn || BringInStatus.movedOff => null,
    BringInStatus.enableRefused => loc.t(
      switch (outcome.enableRefusal) {
        BringInEnableRefusal.shaderFiles || BringInEnableRefusal.networkLink => 'first_run.bring_in.refused',
        _ => 'first_run.bring_in.enable_failed',
      },
      params: {'mod': outcome.libraryName ?? outcome.candidate.libraryName},
    ),
    BringInStatus.notMoved => loc.t(
      _failureKeys[outcome.failure ?? BringInFailure.failed]!,
      params: {'mod': folder},
    ),
    BringInStatus.notStarted => loc.t('first_run.bring_in.not_started', params: {'mod': folder}),
  };
}

/// A line under the grid: an icon in the accent, or grey, and the board's 12px grey text.
class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text, this.grey = false});

  final IconData icon;
  final String text;
  final bool grey;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 15, color: grey ? palette.text3 : palette.accent),
        ),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text2)),
        ),
      ],
    );
  }
}

/// The groups in two columns, each row as tall as its taller card, scrolling inside 404px with the bottom fading out.
/// One column below [twoColumnsFrom], where two would leave a mod's name only a few letters.
class _GroupGrid extends StatelessWidget {
  const _GroupGrid({required this.groups});

  final List<Widget> groups;

  static const double maxHeight = 404;
  static const double twoColumnsFrom = 520;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _grid(constraints.maxWidth >= twoColumnsFrom),
  );

  Widget _grid(bool twoColumns) {
    final rows = <Widget>[
      if (!twoColumns)
        ...groups
      else
        for (var i = 0; i < groups.length; i += 2)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              Expanded(child: groups[i]),
              Expanded(child: i + 1 < groups.length ? groups[i + 1] : const SizedBox.shrink()),
            ],
          ),
    ];
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: maxHeight),
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: const [Colors.black, Colors.black, Colors.transparent],
          stops: [0, bounds.height <= 36 ? 0 : (bounds.height - 36) / bounds.height, 1],
        ).createShader(bounds),
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(right: 4, bottom: 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: rows),
        ),
      ),
    );
  }
}

/// A character's portrait on its element tile, or the question mark of "Not sure whose".
Widget _groupTile(String? characterId, {double size = 34, double radius = 9}) => characterId == null
    ? CharacterTile(groupId: unknownCharacterId, size: size, radius: radius, icon: Icons.question_mark_rounded)
    : CharacterTile(groupId: characterId, size: size, radius: radius);

/// One character's card: its tile, name and [subtitle] over a hairline, then [rows].
class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.characterId, required this.rows, this.subtitle});

  final String? characterId;
  final String? subtitle;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final name = characterId == null ? loc.t('first_run.bring_in.unknown') : libraryGroupName(characterId!, loc);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.line),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: palette.divider))),
              child: Row(
                spacing: 10,
                children: [
                  _groupTile(characterId),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text),
                        ),
                        if (subtitle != null)
                          Text(
                            subtitle!,
                            style: text.labelSmall?.copyWith(fontWeight: FontWeight.w400, color: palette.text3),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            ...rows,
          ],
        ),
      ),
    );
  }
}

/// A folder to pick: its tick, the name it gets in the library, On or Off, and its size once measured. The folder's
/// own name is its tooltip.
class _PickRow extends StatelessWidget {
  const _PickRow({required this.candidate, required this.ticked, required this.size, required this.onTap});

  final BringInCandidate candidate;
  final bool ticked;
  final int? size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final live = !candidate.isOff;
    final name = candidate.libraryName;
    return Semantics(
      checked: ticked,
      label: name,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: candidate.name,
        waitDuration: const Duration(milliseconds: 600),
        child: InkWell(
          onTap: onTap,
          hoverColor: palette.rowHover,
          child: SizedBox(
            height: 36,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                spacing: 10,
                children: [
                  ChoiceCheck(ticked: ticked),
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(
                        color: ticked ? palette.text : palette.text3,
                        decoration: ticked ? null : TextDecoration.lineThrough,
                        decorationColor: palette.check,
                      ),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 5,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: live ? palette.accent : null,
                          border: live ? null : Border.all(color: palette.faint, width: 1.5),
                        ),
                      ),
                      Text(
                        loc.t(live ? 'first_run.bring_in.on' : 'first_run.bring_in.off'),
                        style: text.labelSmall?.copyWith(
                          fontWeight: FontWeight.w400,
                          color: live ? palette.textProse : palette.text3,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(
                    width: 52,
                    child: Text(
                      size == null ? '…' : formatBytes(size!),
                      textAlign: TextAlign.right,
                      style: ZenithType.of(context).monoSmall.copyWith(color: palette.text3),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A folder while the moves run: a tick once moved, a warning once it stayed, a spinner while [now], a dot while it
/// waits.
class _ProgressRow extends StatelessWidget {
  const _ProgressRow({required this.candidate, required this.now, required this.outcome});

  final BringInCandidate candidate;
  final bool now;
  final BringInOutcome? outcome;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme.bodyMedium;
    final outcome = this.outcome;
    final Widget mark;
    final TextStyle? style;
    if (outcome != null) {
      final ok = outcome.status == BringInStatus.movedOn || outcome.status == BringInStatus.movedOff;
      mark = ok
          ? Icon(Icons.check_rounded, size: 14, color: palette.accent)
          : Icon(Icons.warning_amber_rounded, size: 14, color: palette.needsPick.foreground);
      style = text?.copyWith(color: palette.textProse);
    } else if (now) {
      mark = SizedBox.square(
        dimension: 14,
        child: CircularProgressIndicator(strokeWidth: 2, color: palette.accent, backgroundColor: palette.line),
      );
      style = text?.copyWith(fontWeight: FontWeight.w600, color: palette.text);
    } else {
      mark = Container(width: 6, height: 6, decoration: BoxDecoration(shape: BoxShape.circle, color: palette.edge));
      style = text?.copyWith(color: palette.text3);
    }
    return SizedBox(
      height: 36,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          spacing: 10,
          children: [
            SizedBox.square(dimension: 16, child: Center(child: mark)),
            Expanded(child: Text(candidate.libraryName, maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
          ],
        ),
      ),
    );
  }
}

/// The 72px accent square with a tick at the head of All set, its 8px halo and its glow.
class _DoneRing extends StatelessWidget {
  const _DoneRing();

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    const radius = 22.0;
    const halo = 8.0;
    return Align(
      alignment: Alignment.centerLeft,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // The halo is its own box: a spread `BoxShadow` keeps the square's 22px corners, where the board's CSS
          // spread rounds them by 22 + 8.
          Positioned.fill(
            left: -halo,
            top: -halo,
            right: -halo,
            bottom: -halo,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: palette.accent.withValues(alpha: .14),
                borderRadius: BorderRadius.circular(radius + halo),
                boxShadow: [BoxShadow(color: palette.accent.withValues(alpha: .45), blurRadius: 60, spreadRadius: -halo)],
              ),
            ),
          ),
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(color: palette.accent, borderRadius: BorderRadius.circular(radius)),
            child: Icon(Icons.check_rounded, size: 34, color: palette.onAccent),
          ),
        ],
      ),
    );
  }
}

/// A character's 76 by 96 tile on All set with how many of their mods came in, or Other's for [characterId] null.
class _CountTile extends StatelessWidget {
  const _CountTile({required this.characterId, required this.count});

  final String? characterId;
  final int count;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final name = characterId == null ? loc.t('first_run.bring_in.other') : libraryGroupName(characterId!, loc);
    final Widget tile;
    if (characterId == null) {
      tile = Container(
        width: 72,
        height: 92,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: palette.element(ElementTone.neutral).background,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          name,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w400, color: palette.text3),
        ),
      );
    } else {
      tile = CharacterTile(groupId: characterId!, size: 72, height: 92, radius: 12);
    }
    return Tooltip(
      message: name,
      child: Semantics(
        label: '$name, $count',
        excludeSemantics: true,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: palette.ground, width: 2),
          ),
          child: Stack(
            children: [
              tile,
              Positioned(
                right: 5,
                bottom: 5,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 22),
                  height: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: palette.artworkBadge, borderRadius: BorderRadius.circular(6)),
                  child: Text('$count', style: ZenithType.of(context).monoSmall.copyWith(color: palette.text)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A row of All set's summary: an accent icon, what it is, and its value in mono on the right.
class _SummaryRow extends StatelessWidget {
  const _SummaryRow({required this.icon, required this.label, required this.value, this.last = false});

  final IconData icon;
  final String label;
  final String value;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: palette.divider)),
      ),
      child: Row(
        spacing: 12,
        children: [
          Icon(icon, size: 16, color: palette.accent),
          Text(label, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: palette.text)),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ZenithType.of(context).mono.copyWith(color: palette.text2),
            ),
          ),
        ],
      ),
    );
  }
}

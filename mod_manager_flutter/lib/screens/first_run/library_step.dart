import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/button_working.dart';
import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../services/library_folder.dart';
import '../../services/mod_manager_service.dart' show LibraryOverlap;
import '../../services/platform_service.dart' show DriveSpace;
import '../../services/shader_fixes/zzmi_layout.dart';
import '../../utils/byte_format.dart';
import '../../utils/home_relative.dart';
import '../components/character_avatar.dart';
import '../components/character_tile.dart';
import '../components/question_parts.dart';
import '../components/settings/settings_widgets.dart';
import '../components/zenith_controls.dart';
import 'first_run_flow.dart';
import 'first_run_frame.dart';

/// Pick a library folder, the `OnboardingLibrary` board: the suggested folder and any chosen, the drive's free space,
/// and a map of how the library and ZZMI's Mods folder work together (`docs/first-run.md` §5).
class LibraryStep extends StatefulWidget {
  const LibraryStep({
    super.key,
    required this.model,
    required this.zzmi,
    required this.step,
    required this.total,
    required this.home,
    required this.error,
    required this.errorFor,
    required this.writing,
    required this.onBack,
    required this.onContinue,
  });

  final LibraryModel model;

  /// The ZZMI folder Find ZZMI chose.
  final String zzmi;
  final int step;
  final int total;
  final String? home;

  /// Why the last Continue wrote nothing, shown while [errorFor], the folder it was for, is selected.
  final String? error;
  final LibraryChoice? errorFor;
  final bool writing;
  final VoidCallback onBack;

  /// Writes the setup, its wait on disk inside the [WorkSpan].
  final WorkingCallback onContinue;

  @override
  State<LibraryStep> createState() => _LibraryStepState();
}

class _LibraryStepState extends State<LibraryStep> {
  @override
  void initState() {
    super.initState();
    widget.model.openFor(widget.zzmi);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    return ListenableBuilder(
      listenable: widget.model,
      builder: (context, _) {
        final model = widget.model;
        final chosen = model.chosen;
        final suggested = model.suggested;
        final links = linksFolderIn(widget.zzmi);
        final overlap = chosen?.overlap;
        return FirstRunPage(
          step: widget.step,
          total: widget.total,
          top: 48,
          gap: 20,
          title: loc.t('first_run.library.title'),
          lead: loc.t(suggested?.isEarlierLibrary ?? false ? 'first_run.library.lead_earlier' : 'first_run.library.lead'),
          body: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                if (model.choices.isNotEmpty)
                  ChoiceGroup(
                    label: loc.t('first_run.library.group'),
                    spacing: 10,
                    children: [
                      for (final choice in model.choices)
                        LibraryCard(
                          choice: choice,
                          selected: identical(choice, chosen),
                          space: identical(choice, chosen) ? model.space : null,
                          home: widget.home,
                          onTap: () => model.select(choice),
                        ),
                    ],
                  ),
                ChooseFolderCard(label: loc.t('first_run.library.choose'), onTap: () => model.chooseFolder(loc.t('settings.paths.mods'))),
              ],
            ),
            if (chosen != null)
              if (overlap == null)
                FolderMap(library: chosen.path, links: links, home: widget.home)
              else
                RefusedFolderMap(
                  library: chosen.path,
                  links: links,
                  overlap: overlap,
                  home: widget.home,
                  suggestedWorks: suggested != null && !identical(suggested, chosen) && suggested.overlap == null,
                ),
            if (model.refusal case final refusal?) OutsideSandboxText(refusal),
            if (widget.error case final error? when identical(widget.errorFor, chosen))
              Text(error, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.redText)),
            Text(
              loc.t('first_run.library.note'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text3),
            ),
          ],
          footer: FirstRunFooter(
            onBack: widget.writing ? null : widget.onBack,
            continueLabel: chosen?.isEarlierLibrary ?? false ? loc.t('first_run.library.use_this') : null,
            onContinue: null,
            waits: true,
            onWork: model.canContinue ? widget.onContinue : null,
          ),
        );
      },
    );
  }
}

const Map<LibraryOverlap, String> _overlapKeys = {
  LibraryOverlap.same: 'first_run.library.overlap_same',
  LibraryOverlap.leadsTo: 'first_run.library.overlap_leads_to',
  LibraryOverlap.inside: 'first_run.library.overlap_inside',
  LibraryOverlap.contains: 'first_run.library.overlap_contains',
};

/// One folder: its name with Suggested or Your library, its path, what it holds, and while selected the free space of
/// its drive. Red, with the reason, when it overlaps ZZMI's Mods folder.
class LibraryCard extends StatelessWidget {
  const LibraryCard({
    super.key,
    required this.choice,
    required this.selected,
    required this.space,
    required this.home,
    required this.onTap,
  });

  final LibraryChoice choice;
  final bool selected;
  final DriveSpace? space;
  final String? home;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final note = text.bodySmall?.copyWith(color: palette.text3);
    final title = p.basename(choice.path);
    final path = homeRelative(choice.path, home: home);
    final overlap = choice.overlap;
    final refused = selected && overlap != null;
    final contents = choice.contents;

    final facts = <Widget>[];
    // What the card says, for its one label: its children's own semantics are left out.
    final spoken = <String>[];
    if (overlap != null) {
      spoken.add(loc.t(_overlapKeys[overlap]!));
      facts.add(
        Row(
          spacing: 6,
          children: [
            Icon(Icons.error_outline_rounded, size: 14, color: palette.refused.foreground),
            Flexible(
              child: Text(loc.t(_overlapKeys[overlap]!), style: text.bodySmall?.copyWith(color: palette.refused.foreground)),
            ),
          ],
        ),
      );
    } else if (choice.isEarlierLibrary) {
      final counts = loc.t(
        'first_run.library.earlier_counts',
        params: {
          'mods': loc.plural('first_run.library.mods', contents!.folderCount, params: {'count': '${contents.folderCount}'}),
          'characters': loc.plural(
            'first_run.library.characters',
            contents.characterIds.length,
            params: {'count': '${contents.characterIds.length}'},
          ),
        },
      );
      final portraits = contents.characterIds.where((id) => CharacterAvatar.assetPathFor(id) != null).take(5).toList();
      final sized = [counts, if (choice.bytes case final bytes?) formatBytes(bytes)].join(' · ');
      spoken.addAll([loc.t('first_run.library.earlier'), sized, loc.t('first_run.library.picks_up')]);
      facts.add(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            SettingsOk(loc.t('first_run.library.earlier'), top: 0, gap: 8, color: palette.textProse),
            Row(
              spacing: 10,
              children: [
                if (portraits.isNotEmpty) _Portraits(ids: portraits),
                Flexible(
                  child: Text(sized, style: text.bodySmall?.copyWith(color: palette.textProse)),
                ),
              ],
            ),
            Text(loc.t('first_run.library.picks_up'), style: note),
          ],
        ),
      );
    } else if (choice.read) {
      final line = switch (contents) {
        null when choice.suggested => loc.t('first_run.library.new_folder'),
        null => null,
        LibraryFolderContents(folderCount: 0) => loc.t('first_run.library.empty'),
        final held => loc.plural('first_run.library.holds', held.folderCount, params: {'count': '${held.folderCount}'}),
      };
      if (line != null) {
        spoken.add(line);
        facts.add(Text(line, style: note));
      }
    }
    if (selected && overlap == null && space != null) {
      spoken.add(_SpaceMeter.line(loc, space!));
      facts.add(_SpaceMeter(space: space!));
    }

    final badgeLabel = choice.isEarlierLibrary
        ? loc.t('first_run.library.your_library')
        : choice.suggested
            ? loc.t('first_run.library.suggested')
            : null;

    return FirstRunOption(
      selected: selected,
      refused: refused,
      onTap: onTap,
      semanticsLabel: [
        title,
        ?badgeLabel,
        path,
        ...spoken,
      ].join(', '),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 14,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: ChoiceRadio(selected: selected, color: refused ? palette.refused.foreground : null),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(title, style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text)),
                    if (badgeLabel != null) ZenithBadge(label: badgeLabel, tone: palette.badgeOn),
                  ],
                ),
                Text(path, style: ZenithType.of(context).mono.copyWith(color: palette.text2)),
                ...facts,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Up to five portraits, each overlapping the one before, as the board draws them.
class _Portraits extends StatelessWidget {
  const _Portraits({required this.ids});

  final List<String> ids;

  static const double _size = 24;
  static const double _overlap = 7;

  @override
  Widget build(BuildContext context) {
    final ground = ZenithPalette.of(context).card;
    return SizedBox(
      width: _size + (ids.length - 1) * (_size - _overlap),
      height: _size,
      child: Stack(
        children: [
          for (var i = 0; i < ids.length; i++)
            Positioned(
              left: i * (_size - _overlap),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: ground, width: 2),
                ),
                child: CharacterTile(groupId: ids[i], size: _size - 4, radius: 5),
              ),
            ),
        ],
      ),
    );
  }
}

/// The selected folder's drive: a meter of what is used, and "212 GB free of 931 GB on this drive".
class _SpaceMeter extends StatelessWidget {
  const _SpaceMeter({required this.space});

  final DriveSpace space;

  /// "212 GB free of 931 GB on this drive".
  static String line(AppLocalizations loc, DriveSpace space) => loc.t(
    'first_run.library.space',
    params: {'free': formatBytes(space.freeBytes), 'total': formatBytes(space.totalBytes)},
  );

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final used =space.totalBytes <= 0 ? 0.0 : 1 - space.freeBytes / space.totalBytes;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: SizedBox(
              height: 6,
              child: ColoredBox(
                color: palette.track,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    key: const ValueKey('library-space-used'),
                    widthFactor: used.clamp(0.0, 1.0),
                    heightFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: palette.check, borderRadius: BorderRadius.circular(3)),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Text(line(context.loc, space), style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text3)),
        ],
      ),
    );
  }
}

/// A folder's 36px tile on the map: the library's in the accent, ZZMI's grey, a refused folder's red.
class _MapTile extends StatelessWidget {
  const _MapTile({required this.icon, this.library = false, this.refused = false});

  final IconData icon;
  final bool library;
  final bool refused;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final (Color fill, Color border, Color mark) = refused
        ? (palette.refusedNote.background, palette.refusedNote.border!, palette.refused.foreground)
        : library
        ? (
            Color.lerp(palette.chip, palette.accent, .10)!,
            Color.lerp(palette.line, palette.accent, .5)!,
            palette.accent,
          )
        : (palette.chip, palette.line, palette.text2);
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Icon(icon, size: 16, color: mark),
    );
  }
}

/// A folder on the map: its tile, its name in bold beside its path, and what it holds under them.
class _MapNode extends StatelessWidget {
  const _MapNode({required this.tile, required this.name, required this.path, required this.line, this.lineColor});

  final Widget tile;
  final String name;
  final String path;
  final String line;
  final Color? lineColor;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    return Row(
      spacing: 12,
      children: [
        tile,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.end,
                children: [
                  Text(name, style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text)),
                  Text(path, style: ZenithType.of(context).mono.copyWith(color: palette.text2, height: 1.45)),
                ],
              ),
              Text(line, style: text.bodySmall?.copyWith(color: lineColor ?? palette.text3)),
            ],
          ),
        ),
      ],
    );
  }
}

/// How the two folders work together: the library, the dashed links to the mods turned on, and ZZMI's Mods folder.
class FolderMap extends StatelessWidget {
  const FolderMap({super.key, required this.library, required this.links, required this.home});

  final String library;
  final String links;
  final String? home;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    return Semantics(
      container: true,
      label: loc.t('first_run.library.map_label'),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        decoration: BoxDecoration(
          color: palette.folderMap,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: palette.divider),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _MapNode(
              tile: const _MapTile(icon: Icons.folder_outlined, library: true),
              name: loc.t('first_run.library.map_library'),
              path: homeRelative(library, home: home),
              line: loc.t('first_run.library.map_library_line'),
            ),
            SizedBox(
              height: 34,
              child: Row(
                spacing: 12,
                children: [
                  SizedBox(
                    width: 36,
                    child: Center(child: _FlowingDashes(color: palette.accent)),
                  ),
                  Text(
                    loc.t('first_run.library.map_links').toUpperCase(),
                    style: ZenithType.of(context).monoSmall.copyWith(color: palette.accent),
                  ),
                ],
              ),
            ),
            _MapNode(
              tile: const _MapTile(icon: Icons.link_rounded),
              name: loc.t('first_run.library.map_zzmi'),
              path: homeRelative(links, home: home),
              line: loc.t('first_run.library.map_zzmi_line'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The folder map's links: a 2px line of 5px dashes 4px apart flowing down from the library to ZZMI's Mods folder.
/// Still with reduced motion.
class _FlowingDashes extends StatefulWidget {
  const _FlowingDashes({required this.color});

  final Color color;

  @override
  State<_FlowingDashes> createState() => _FlowingDashesState();
}

class _FlowingDashesState extends State<_FlowingDashes> with SingleTickerProviderStateMixin {
  late final AnimationController _flow = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _flow.stop();
      _flow.value = 0;
    } else if (!_flow.isAnimating) {
      _flow.repeat();
    }
  }

  @override
  void dispose() {
    _flow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size(2, 34), painter: _DashesDown(color: widget.color, flow: _flow));
}

/// Paints [_FlowingDashes], the pattern moved down by [flow].
class _DashesDown extends CustomPainter {
  _DashesDown({required this.color, required this.flow}) : super(repaint: flow);

  final Color color;
  final Animation<double> flow;

  static const double _dash = 5;
  static const double _gap = 4;

  @override
  void paint(Canvas canvas, Size size) {
    const period = _dash + _gap;
    // The board moves its pattern 18px, two periods, every 1.1 s.
    final shift = flow.value * period * 2 % period;
    final paint = Paint()..color = color;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (var y = shift - period; y < size.height; y += period) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, _dash), paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DashesDown old) => old.color != color || old.flow != flow;
}

/// The map of a folder that overlaps ZZMI's Mods folder: the outer folder, the inner one under it with why that fails,
/// and what to pick instead.
class RefusedFolderMap extends StatelessWidget {
  const RefusedFolderMap({
    super.key,
    required this.library,
    required this.links,
    required this.overlap,
    required this.home,
    required this.suggestedWorks,
  });

  final String library;
  final String links;
  final LibraryOverlap overlap;
  final String? home;

  /// Whether to add that the suggested folder works.
  final bool suggestedWorks;

  /// [path] relative to the folder holding [outer], or from home when it isn't under it.
  String _under(String outer, String path) {
    final parent = p.dirname(outer);
    return p.isWithin(parent, path) ? p.relative(path, from: parent) : homeRelative(path, home: home);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final holds = overlap == LibraryOverlap.contains;
    Widget zzmiNode(String path, String line, {bool refused = false}) => _MapNode(
      tile: _MapTile(icon: Icons.link_rounded, refused: refused),
      name: loc.t('first_run.library.map_zzmi'),
      path: path,
      line: line,
      lineColor: refused ? palette.refusedMap.foreground : null,
    );
    Widget libraryNode(String path, String line, {bool refused = false}) => _MapNode(
      tile: _MapTile(icon: Icons.folder_outlined, library: !refused, refused: refused),
      name: loc.t('first_run.library.map_library'),
      path: path,
      line: line,
      lineColor: refused ? palette.refusedMap.foreground : null,
    );
    final outer = holds
        ? libraryNode(homeRelative(library, home: home), loc.t('first_run.library.map_library_line'))
        : zzmiNode(homeRelative(links, home: home), loc.t('first_run.library.bad_zzmi_line'));
    final inner = holds
        ? zzmiNode(_under(library, links), loc.t('first_run.library.bad_holds_line'), refused: true)
        : libraryNode(_under(links, library), loc.t('first_run.library.bad_library_line'), refused: true);
    final advice = [
      loc.t(holds ? 'first_run.library.pick_apart' : 'first_run.library.pick_outside'),
      if (suggestedWorks) loc.t('first_run.library.suggested_works'),
    ].join(' ');

    return Semantics(
      container: true,
      label: loc.t('first_run.library.bad_map_label'),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        decoration: BoxDecoration(
          color: palette.refusedMap.background,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: palette.refusedMap.border!),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            outer,
            Container(
              margin: const EdgeInsets.only(top: 10, left: 18),
              padding: const EdgeInsets.only(left: 30),
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: palette.refused.border!, width: 2)),
              ),
              child: inner,
            ),
            Container(
              margin: const EdgeInsets.only(top: 14),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: palette.refusedNote.background,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: palette.refusedNote.border!),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 10,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(Icons.error_outline_rounded, size: 16, color: palette.refused.foreground),
                  ),
                  Expanded(
                    child: Text(
                      advice,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.refusedNote.foreground),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

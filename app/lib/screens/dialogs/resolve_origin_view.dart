/// The parts the Update tracking dialog is drawn from (board `TrackingModal`): a numbered step,
/// the page's link and its Found card, the "I don't know which file" link and the dated card it shows,
/// the ordered list of patches and its rows, the download card, the card that names what a patch-shaped folder patches,
/// and the quiet buttons for the answers that are not a file.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/gamebanana/gamebanana.dart';
import '../../models/mod_download.dart';
import '../../services/gamebanana/character_skins_tree.dart';
import '../../services/gamebanana/remote_mod_metadata.dart';
import '../../utils/gamebanana_url.dart';
import '../../utils/relative_age.dart';
import '../../utils/url_utils.dart';
import '../../utils/zzz_characters.dart' show characterById;
import '../components/character_tile.dart';
import '../components/folder_downloads_summary.dart' show downloadName;
import '../components/mod_detail_parts.dart' show DownloadTitle, LayerRow, LayerRowLook;
import '../components/question_parts.dart' show ChoiceCheck, NumberBox;
import '../components/resolve/resolve_fragments.dart' show formatResolveDate;
import '../components/zenith_controls.dart';

/// One step: its number box, filled once [done] and with a tick in place of the number when [tick] is set,
/// its [title] with an optional [trailing] word and an [action] at the right, and [children] under it.
class ResolveStep extends StatelessWidget {
  const ResolveStep({
    super.key,
    required this.number,
    required this.title,
    required this.children,
    this.done = false,
    this.tick = false,
    this.trailing,
    this.action,
  });

  final int number;
  final String title;
  final bool done;
  final bool tick;
  final String? trailing;
  final Widget? action;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Row(
          spacing: 10,
          children: [
            NumberBox(number: number, done: done, tick: tick),
            // With an action the title takes the room up to it, so the action sits at the right.
            Flexible(
              fit: action == null ? FlexFit.loose : FlexFit.tight,
              child: Semantics(
                header: true,
                child: Text(title, style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text)),
              ),
            ),
            if (trailing case final word?) Text(word, style: text.bodySmall?.copyWith(color: palette.text3)),
            ?action,
          ],
        ),
        ...children,
      ],
    );
  }
}

/// The bound page's address in a read-only field with a button that opens it, and "Search instead" beside it.
class ResolvePageLink extends StatelessWidget {
  const ResolvePageLink({super.key, required this.modId, required this.onSearchInstead});

  final int modId;
  final VoidCallback? onSearchInstead;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final url = gameBananaModUrl(modId);
    return Row(
      spacing: 8,
      children: [
        Expanded(
          child: Semantics(
            label: loc.t('mods.resolve.link_label'),
            value: url,
            readOnly: true,
            child: Container(
              height: 36,
              padding: const EdgeInsets.only(left: 12, right: 3),
              decoration: BoxDecoration(
                color: palette.field,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: palette.fieldBorder),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: ExcludeSemantics(
                      child: Text(
                        url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ZenithType.of(context).mono.copyWith(color: palette.text),
                      ),
                    ),
                  ),
                  IconButton(
                    style: smallButtonStyle(context, iconOnly: true),
                    tooltip: loc.t('mods.resolve.open_page'),
                    onPressed: () => launchExternalUrl(context, url),
                    icon: const Icon(Icons.open_in_new_rounded, size: 15),
                  ),
                ],
              ),
            ),
          ),
        ),
        OutlinedButton(onPressed: onSearchInstead, child: Text(loc.t('mods.resolve.search_instead'))),
      ],
    );
  }
}

/// "by {author} · {character} · {n} files · newest uploaded {age}" for a fetched page.
/// The author and the character are named when [result], the search result the page was picked from, carries them:
/// the record holds neither.
/// The count and the newest date are both of the page's current files, so an archived file never dates the page.
String resolveFoundLine(AppLocalizations loc, GbMod record, {GbMod? result, DateTime? now}) {
  final files = record.currentFiles ?? record.allFiles ?? const <GbFile>[];
  DateTime? newest;
  for (final file in files) {
    final date = file.dateAdded;
    if (date != null && (newest == null || date.isAfter(newest))) newest = date;
  }
  return [
    if ((result ?? record).submitter?.name case final by? when by.trim().isNotEmpty)
      loc.t('library.details.by', params: {'author': by}),
    if (result != null) ?resolveFoundCharacter(result),
    loc.plural('mods.resolve.found_files', files.length, params: {'count': '${files.length}'}),
    if (newest != null)
      loc.t('mods.resolve.found_newest', params: {'age': relativeAgeLabel(loc, newest, now ?? DateTime.now().toUtc())}),
  ].join(' · ');
}

/// The agent [page] is filed under, by name: never a category, and nothing for a page of another type.
/// [page] is a search result, which names its root, so the agent is found without the Character Skins tree.
String? resolveFoundCharacter(GbMod page) =>
    switch (RemoteModMetadata.characterIdForMod(page, tree: CharacterSkinsTree.empty)) {
      final id? => characterById(id)?.fullName,
      null => null,
    };

/// The page the folder is bound to: its tile, name and [line], and the Found badge once it has loaded.
/// [line] null shows a spinner where it goes.
class ResolveFoundCard extends StatelessWidget {
  const ResolveFoundCard({super.key, required this.characterId, required this.name, required this.line});

  final String characterId;
  final String name;
  final String? line;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.outline),
      ),
      child: Row(
        spacing: 12,
        children: [
          CharacterGroundTile(characterId: characterId, width: 72, height: 48, radius: 8, spacing: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text)),
                if (line case final line?)
                  Text(line, style: text.bodySmall?.copyWith(color: palette.text3))
                else
                  const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              ],
            ),
          ),
          if (line != null) ZenithBadge(label: loc.t('mods.resolve.found'), tone: palette.badgeInfo),
        ],
      ),
    );
  }
}

/// A quiet link-styled button with an icon in the accent (the board's `.lnk`): 12px prose text over an underline.
/// A null [onPressed] dims it, and [tooltip] says why.
class ResolveLink extends StatefulWidget {
  const ResolveLink({super.key, required this.icon, required this.label, required this.onPressed, this.tooltip});

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final String? tooltip;

  @override
  State<ResolveLink> createState() => _ResolveLinkState();
}

class _ResolveLinkState extends State<ResolveLink> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final enabled = widget.onPressed != null;
    final colour = enabled && (_hovered || _focused) ? palette.text : palette.textProse;
    Widget link = FocusableActionDetector(
      enabled: enabled,
      mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onShowHoverHighlight: (on) => setState(() => _hovered = on),
      onShowFocusHighlight: (on) => setState(() => _focused = on),
      actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onPressed?.call())},
      child: Semantics(
        button: true,
        enabled: enabled,
        label: widget.label,
        excludeSemantics: true,
        onTap: widget.onPressed,
        child: GestureDetector(
          onTap: widget.onPressed,
          child: Opacity(
            opacity: enabled ? 1 : .5,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                Icon(widget.icon, size: 14, color: palette.accent),
                // An underline drawn as a border, so it sits clear of the text as the board's offset underline does.
                Container(
                  padding: const EdgeInsets.only(bottom: 1),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: palette.edge))),
                  child: Text(widget.label, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colour)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (widget.tooltip case final tip?) link = Tooltip(message: tip, child: link);
    return link;
  }
}

/// The month abbreviations a calendar tile heads with, January first.
const List<String> _monthKeys = [
  'mods.resolve.month_jan',
  'mods.resolve.month_feb',
  'mods.resolve.month_mar',
  'mods.resolve.month_apr',
  'mods.resolve.month_may',
  'mods.resolve.month_jun',
  'mods.resolve.month_jul',
  'mods.resolve.month_aug',
  'mods.resolve.month_sep',
  'mods.resolve.month_oct',
  'mods.resolve.month_nov',
  'mods.resolve.month_dec',
];

/// "I don't know which file" as an answer (the board's `.dated`): a calendar tile of [date], a [title] and a [body],
/// and a small button that takes the answer back to the file list.
class ResolveDatedCard extends StatelessWidget {
  const ResolveDatedCard({
    super.key,
    required this.date,
    required this.title,
    required this.body,
    required this.onPickFile,
  });

  final DateTime date;
  final String title;
  final String body;
  final VoidCallback? onPickFile;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final small = ZenithType.of(context).calendar;
    final day = date.toLocal();
    final tile = Container(
      width: 64,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.field,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Color.lerp(palette.line, palette.accent, .45)!),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: Color.lerp(palette.card, palette.accent, .22),
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Text(
              loc.t(_monthKeys[day.month - 1]),
              textAlign: TextAlign.center,
              style: small.copyWith(fontWeight: FontWeight.w700, letterSpacing: 1.2, color: palette.text),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '${day.day}',
              textAlign: TextAlign.center,
              style: text.headlineMedium?.copyWith(height: 1.45, letterSpacing: 0, color: palette.text),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('${day.year}', textAlign: TextAlign.center, style: small.copyWith(color: palette.text3)),
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: Color.lerp(palette.field, palette.accent, .05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Color.lerp(palette.line, palette.accent, .4)!),
      ),
      child: Row(
        spacing: 16,
        children: [
          ExcludeSemantics(child: tile),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(title, style: text.titleSmall?.copyWith(color: palette.text)),
                Text(body, style: text.bodySmall?.copyWith(color: palette.text2)),
              ],
            ),
          ),
          OutlinedButton(
            style: smallButtonStyle(context),
            onPressed: onPickFile,
            child: Text(loc.t('mods.resolve.pick_file_instead')),
          ),
        ],
      ),
    );
  }
}

/// An answer that is not a file, as a quiet 30px button with what it does under it.
class ResolveHatch extends StatelessWidget {
  const ResolveHatch({super.key, required this.icon, required this.label, required this.hint, required this.onPressed});

  final IconData icon;
  final String label;
  final String hint;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: [
        TextButton.icon(
          style: smallButtonStyle(context).merge(
            const ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8))),
          ),
          onPressed: onPressed,
          icon: Icon(icon, size: 15),
          label: Text(label),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Text(hint, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text3)),
        ),
      ],
    );
  }
}

/// One patch in step 3 (the board's `.prow`): its [grip] when it can be moved, its [position] in the order,
/// its tile, its name linked to its page, what is known of its file, and its × when [onRemove] is given.
/// [note] says why a row has no ×. [lifted] draws it as the row being dragged.
class ResolvePatchRow extends StatelessWidget {
  const ResolvePatchRow({
    super.key,
    required this.characterId,
    required this.download,
    required this.folderName,
    required this.page,
    required this.position,
    this.grip,
    this.lifted = false,
    this.file,
    this.date,
    this.author,
    this.note,
    this.onRemove,
  });

  final String characterId;
  final ModDownload download;

  /// The folder's name, which a layer with no page and no name of its own is called by.
  final String folderName;

  /// The patch's page, when this session holds it.
  final GbMod? page;
  final int position;
  final Widget? grip;
  final bool lifted;
  final String? file;
  final DateTime? date;
  final String? author;
  final String? note;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final quiet = Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text3);
    final facts = <InlineSpan>[
      if (file case final file?) TextSpan(text: file, style: ZenithType.of(context).mono.copyWith(color: palette.text3)),
      if (date case final date?) TextSpan(text: loc.t('library.details.uploaded_on', params: {'date': formatResolveDate(date)})),
      if (author case final by?) TextSpan(text: loc.t('library.details.by', params: {'author': by})),
    ];
    final name = downloadName(loc, download, folderName: folderName, fetched: page?.name);
    return LayerRow(
      look: lifted ? LayerRowLook.lifted : LayerRowLook.field,
      characterId: characterId,
      leading: [grip ?? const SizedBox(width: 22), NumberBox(number: position)],
      title: DownloadTitle(download: download, folderName: folderName, page: page),
      lines: [
        if (facts.isNotEmpty)
          Text.rich(
            TextSpan(children: [
              for (var i = 0; i < facts.length; i++) ...[if (i > 0) const TextSpan(text: ' · '), facts[i]],
            ]),
            style: quiet,
          ),
        if (note case final note?) Text(note, style: quiet),
      ],
      trailing: [
        if (onRemove case final remove?)
          IconButton(
            style: smallButtonStyle(context, iconOnly: true),
            tooltip: loc.t('mods.resolve.step3_remove', params: {'name': name}),
            onPressed: remove,
            icon: const Icon(Icons.close_rounded, size: 16),
          )
        else
          const SizedBox(width: 4),
      ],
    );
  }
}

/// A row's handle in [PatchOrderList] (the board's `.grip`): six dots on a 22×30 target, a ground under the pointer,
/// an accent ring while it has keyboard focus, and the accent while its row is [lifted].
class _Grip extends StatefulWidget {
  const _Grip({
    required this.label,
    required this.lifted,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.onStep,
  });

  final String label;
  final bool lifted;
  final VoidCallback onStart;
  final ValueChanged<double> onUpdate;
  final VoidCallback onEnd;

  /// A press of ↑ (-1) or ↓ (1) while it has focus.
  final ValueChanged<int> onStep;

  @override
  State<_Grip> createState() => _GripState();
}

class _GripState extends State<_Grip> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final colour = widget.lifted
        ? palette.accent
        : _focused
            ? palette.text
            : _hovered
                ? palette.textProse
                : palette.grip;
    return Tooltip(
      message: loc.t('mods.resolve.step3_grip_tooltip'),
      child: FocusableActionDetector(
        mouseCursor: widget.lifted ? SystemMouseCursors.grabbing : SystemMouseCursors.grab,
        onShowHoverHighlight: (on) => setState(() => _hovered = on),
        onShowFocusHighlight: (on) => setState(() => _focused = on),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.arrowUp): _StepIntent(-1),
          SingleActivator(LogicalKeyboardKey.arrowDown): _StepIntent(1),
        },
        actions: {_StepIntent: CallbackAction<_StepIntent>(onInvoke: (intent) => widget.onStep(intent.by))},
        child: Semantics(
          button: true,
          label: widget.label,
          excludeSemantics: true,
          child: GestureDetector(
            onVerticalDragStart: (_) => widget.onStart(),
            onVerticalDragUpdate: (details) => widget.onUpdate(details.delta.dy),
            onVerticalDragEnd: (_) => widget.onEnd(),
            onVerticalDragCancel: widget.onEnd,
            child: Container(
              width: 22,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _hovered && !widget.lifted ? palette.raised : null,
                borderRadius: BorderRadius.circular(6),
              ),
              foregroundDecoration: _focused
                  ? BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: palette.accent, width: 2))
                  : null,
              child: Icon(Icons.drag_indicator_rounded, size: 14, color: colour),
            ),
          ),
        ),
      ),
    );
  }
}

class _StepIntent extends Intent {
  const _StepIntent(this.by);

  final int by;
}

/// A list of rows the user puts in order by dragging a row's handle, or with ↑ and ↓ on a focused handle
/// (the board's `.plist`).
/// While a row is dragged it is drawn lifted in the place it would land, with a 2px accent line above that place,
/// and the rows are numbered as they would be after the drop. The list keeps its height, so nothing under it moves.
///
/// The order is the caller's: a drop or a key press asks [onMove] to move the row at `from` to `to`,
/// its index once moved, and the caller decides whether it may.
/// The first [fixed] rows have no handle and nothing lands above them.
/// [ids] say which row is which across a move, so a focused handle keeps its focus.
class PatchOrderList extends StatefulWidget {
  const PatchOrderList({
    super.key,
    required this.ids,
    required this.itemBuilder,
    required this.gripLabel,
    required this.onMove,
    required this.label,
    this.fixed = 0,
    this.enabled = true,
  });

  final List<Object> ids;

  /// Builds the row at [index], drawn at [place] in the list, with [grip] as its handle (null for a fixed row)
  /// and [lifted] while it is dragged.
  final Widget Function(BuildContext context, int index, int place, Widget? grip, bool lifted) itemBuilder;

  /// What a screen reader calls the handle of the row at an index.
  final String Function(int index) gripLabel;
  final void Function(int from, int to) onMove;

  /// What a screen reader calls the list.
  final String label;
  final int fixed;
  final bool enabled;

  @override
  State<PatchOrderList> createState() => _PatchOrderListState();
}

class _PatchOrderListState extends State<PatchOrderList> {
  static const double _gap = 6;

  final GlobalKey _stack = GlobalKey();
  final Map<Object, GlobalKey> _keys = {};

  /// The row being dragged, how far it has moved, and the rows' places when the drag began.
  int? _dragging;
  double _dy = 0;
  List<Rect> _rects = const [];

  GlobalKey _keyOf(Object id) => _keys.putIfAbsent(id, GlobalKey.new);

  void _start(int index) {
    final stack = _stack.currentContext?.findRenderObject() as RenderBox?;
    if (stack == null) return;
    final rects = <Rect>[];
    for (final id in widget.ids) {
      final box = _keys[id]?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null) return;
      rects.add(box.localToGlobal(Offset.zero, ancestor: stack) & box.size);
    }
    setState(() {
      _dragging = index;
      _dy = 0;
      _rects = rects;
    });
  }

  /// Where the dragged row would land: its index once moved, never above the fixed rows.
  int get _target {
    final from = _dragging!;
    final centre = _rects[from].center.dy + _dy;
    var to = 0;
    for (var i = 0; i < _rects.length; i++) {
      if (i != from && _rects[i].center.dy < centre) to++;
    }
    return math.max(to, widget.fixed);
  }

  /// The top of the place the dragged row would land in, with the other rows closed up around it.
  double get _landingTop {
    final from = _dragging!;
    final others = [for (var i = 0; i < _rects.length; i++) if (i != from) _rects[i]];
    var y = _rects.first.top;
    for (final rect in others.take(_target)) {
      y += rect.height + _gap;
    }
    return y;
  }

  /// The rows' indexes in the order drawn: while dragging, the dragged row's empty place moved to where it would land.
  List<int> get _drawn {
    final indexes = [for (var i = 0; i < widget.ids.length; i++) i];
    final from = _dragging;
    if (from == null) return indexes;
    return indexes
      ..removeAt(from)
      ..insert(_target, from);
  }

  void _end() {
    final from = _dragging;
    if (from == null) return;
    final to = _target;
    setState(() => _dragging = null);
    if (to != from) widget.onMove(from, to);
  }

  void _step(int index, int by) {
    final to = index + by;
    if (to < widget.fixed || to >= widget.ids.length) return;
    widget.onMove(index, to);
  }

  @override
  void didUpdateWidget(PatchOrderList old) {
    super.didUpdateWidget(old);
    _keys.removeWhere((id, _) => !widget.ids.contains(id));
    if (_dragging != null && old.ids.length != widget.ids.length) _dragging = null;
  }

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final dragging = _dragging;
    Widget? grip(int index, {bool lifted = false}) => index < widget.fixed || !widget.enabled
        ? null
        : _Grip(
            label: widget.gripLabel(index),
            lifted: lifted,
            onStart: () => _start(index),
            onUpdate: (dy) => setState(() => _dy += dy),
            onEnd: _end,
            onStep: (by) => _step(index, by),
          );
    return Semantics(
      container: true,
      label: widget.label,
      child: Stack(
        key: _stack,
        clipBehavior: Clip.none,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: _gap,
            children: [
              // Keyed, so the dragged row's element, and the drag its handle is running, survive its place moving.
              // The dragged row keeps its place here unseen, so the list keeps its height;
              // the lifted copy is drawn over it last, so its shadow falls on the rows after it.
              for (final (place, i) in _drawn.indexed)
                KeyedSubtree(
                  key: _keyOf(widget.ids[i]),
                  child: Opacity(opacity: i == dragging ? 0 : 1, child: widget.itemBuilder(context, i, place, grip(i), false)),
                ),
            ],
          ),
          if (dragging != null) ...[
            Positioned(
              left: 0,
              right: 0,
              top: _landingTop - _gap / 2 - 1,
              child: IgnorePointer(
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(height: 2, decoration: BoxDecoration(color: palette.accent, borderRadius: BorderRadius.circular(2))),
                    Positioned(
                      left: -3,
                      top: -3,
                      child: Container(width: 8, height: 8, decoration: BoxDecoration(color: palette.accent, shape: BoxShape.circle)),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: _landingTop,
              child: IgnorePointer(
                child: Transform.translate(
                  offset: const Offset(6, 0),
                  child: Transform.rotate(
                    angle: -.6 * math.pi / 180,
                    child: widget.itemBuilder(context, dragging, _target, grip(dragging, lifted: true), true),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A checkbox card (the board's download card): a bold [title] with [note] under it. The whole card toggles it.
class ResolveCheckCard extends StatelessWidget {
  const ResolveCheckCard({super.key, required this.value, required this.onChanged, required this.title, required this.note});

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String title;
  final String note;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: palette.outline));
    final toggle = onChanged == null ? null : () => onChanged!(!value);
    return Semantics(
      checked: value,
      enabled: toggle != null,
      child: Material(
        color: palette.card,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          hoverColor: palette.rowHover,
          onTap: toggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Padding(padding: const EdgeInsets.only(top: 1), child: ChoiceCheck(ticked: value)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(title, style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text)),
                      Text(note, style: text.bodySmall?.copyWith(color: palette.text3)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A card that opens a further step: [label] with a chevron after it. A null [onTap] dims it.
class ResolveOpenCard extends StatelessWidget {
  const ResolveOpenCard({super.key, required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: palette.line));
    return Opacity(
      opacity: onTap == null ? .5 : 1,
      child: Material(
        color: palette.field,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          hoverColor: palette.rowHover,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              spacing: 12,
              children: [
                Icon(icon, size: 16, color: palette.text2),
                Expanded(
                  child: Text(label, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: palette.text)),
                ),
                Icon(Icons.chevron_right_rounded, size: 18, color: palette.text3),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

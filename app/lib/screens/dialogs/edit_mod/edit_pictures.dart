import 'dart:io';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/button_feedback.dart';
import '../../../core/constants.dart';
import '../../../core/palette.dart';
import '../../../core/type_scale.dart';
import '../../../l10n/app_localizations.dart';
import '../../../models/character_info.dart';
import '../../../models/edit_image.dart';
import '../../../models/origin_enums.dart';
import '../../../services/gamebanana/file_selection.dart';
import '../../../services/installed_record.dart';
import '../../../utils/state_providers.dart';
import '../../../utils/zzz_characters.dart';
import '../../components/character_tile.dart' show elementToneOf;
import '../../components/resolve/resolve_fragments.dart' show formatResolveDate;
import '../../components/threshold_draggable.dart';
import '../../components/zenith_controls.dart';
import '../../shell/keycap.dart' show placeholderSentence;

/// The image files among [paths], for a drop.
List<EditImage> droppedImages(Iterable<String> paths) => [
  for (final path in paths)
    if (AppConstants.imageExtensions.contains(p.extension(path).toLowerCase())) EditImage.picked(path),
];

/// [images] with [image] at place [to], counted without it.
List<EditImage> movePicture(List<EditImage> images, EditImage image, int to) {
  final rest = images.where((e) => e != image).toList();
  return rest..insert(to.clamp(0, rest.length), image);
}

/// The place in a grid of [count] square cells, [columns] a row and [gap] apart, that [at] is over, or null when it is
/// away from the grid. Half a cell around the grid still counts, and so does the room after the last picture, as last.
int? pictureSlotAt(Offset at, {required double cell, required double gap, required int columns, required int count}) {
  if (count == 0) return null;
  final step = cell + gap;
  // The add cell after the last picture is part of the grid.
  final rows = count ~/ columns + 1;
  final bounds = Rect.fromLTWH(0, 0, step * columns - gap, step * rows - gap).inflate(cell / 2);
  if (!bounds.contains(at)) return null;
  final column = ((at.dx + gap / 2) / step).floor().clamp(0, columns - 1);
  final row = ((at.dy + gap / 2) / step).floor().clamp(0, rows - 1);
  return (row * columns + column).clamp(0, count - 1);
}

/// The Pictures part of Edit info: one picture large, a grid of them all in order, and a cell that opens the file
/// picker. The first picture is the cover.
///
/// A press shows a picture large and never changes the order. Dragging sorts: the others move aside as it goes, and
/// Escape or a drop away from the grid puts it back. With the keyboard on the pictures the arrows go from picture to
/// picture, Ctrl with an arrow moves the one shown and Delete takes it out. Files can be dropped on it ([onDrop]).
class EditPictures extends StatefulWidget {
  const EditPictures({
    super.key,
    required this.modName,
    required this.characterId,
    required this.images,
    required this.onPick,
    required this.onChanged,
    required this.onDrop,
    required this.focusNode,
  });

  /// Taken when the pointer goes down anywhere on the pictures, so Ctrl+V there pastes a picture rather than text into
  /// the field that had the focus, and the arrows and Delete work on the pictures.
  final FocusNode focusNode;

  final String modName;
  final String characterId;
  final List<EditImage> images;
  final VoidCallback onPick;

  /// The pictures in their new order, or without the one taken out.
  final ValueChanged<List<EditImage>> onChanged;
  final ValueChanged<List<EditImage>> onDrop;

  @override
  State<EditPictures> createState() => _EditPicturesState();
}

class _EditPicturesState extends State<EditPictures> {
  static const int _columns = 3;
  static const double _gap = 6;
  static final _arrows = {
    LogicalKeyboardKey.arrowLeft: -1,
    LogicalKeyboardKey.arrowRight: 1,
    LogicalKeyboardKey.arrowUp: -_columns,
    LogicalKeyboardKey.arrowDown: _columns,
  };

  final GlobalKey _gridKey = GlobalKey();
  final FocusNode _gridFocus = FocusNode(debugLabel: 'pictures');

  /// The picture shown large; the cover until one is pressed.
  EditImage? _shown;

  /// The picture being dragged, and the place it would land in, null while that is where it came from.
  final ValueNotifier<EditImage?> _dragged = ValueNotifier(null);
  int? _slot;

  /// Whether the last press of Escape went to a drag.
  bool _escapeTaken = false;

  /// The order on screen, which during a drag is the one a drop would leave.
  List<EditImage> get _order => switch ((_dragged.value, _slot)) {
    (final image?, final slot?) => movePicture(widget.images, image, slot),
    _ => widget.images,
  };

  EditImage? get _current => widget.images.contains(_shown) ? _shown : widget.images.firstOrNull;

  @override
  void didUpdateWidget(EditPictures old) {
    super.didUpdateWidget(old);
    final added = widget.images.where((image) => !old.images.contains(image)).firstOrNull;
    if (added != null && _dragged.value == null) _shown = added;
  }

  @override
  void dispose() {
    _gridFocus.dispose();
    _dragged.dispose();
    super.dispose();
  }

  void _show(EditImage image) {
    _gridFocus.requestFocus();
    setState(() => _shown = image);
  }

  void _move(EditImage image, int to) {
    setState(() => _shown = image);
    widget.onChanged(movePicture(widget.images, image, to));
  }

  void _remove(EditImage image) {
    final at = widget.images.indexOf(image);
    final left = widget.images.where((e) => e != image).toList();
    if (image == _current) setState(() => _shown = left.isEmpty ? null : left[at.clamp(0, left.length - 1)]);
    // The empty grid can't hold the keyboard, and Ctrl+V still belongs here.
    if (left.isEmpty) widget.focusNode.requestFocus();
    widget.onChanged(left);
  }

  void _dragStarted(EditImage image) => setState(() {
    _shown = image;
    _slot = null;
    _dragged.value = image;
  });

  void _dragMoved(Offset pointer, double cell) {
    final grid = _gridKey.currentContext?.findRenderObject();
    if (_dragged.value == null || grid is! RenderBox) return;
    final slot = pictureSlotAt(
      grid.globalToLocal(pointer),
      cell: cell,
      gap: _gap,
      columns: _columns,
      count: widget.images.length,
    );
    if (slot != _slot) setState(() => _slot = slot);
  }

  void _dragEnded() {
    final image = _dragged.value;
    if (image == null) return;
    final order = _order;
    _cancelDrag();
    widget.onChanged(order);
  }

  void _cancelDrag() => setState(() {
    _dragged.value = null;
    _slot = null;
  });

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.escape) return _onEscape(event);
    final current = _current;
    final onPictures = _gridFocus.hasPrimaryFocus || node.hasPrimaryFocus;
    if (event is KeyUpEvent || !onPictures || current == null || _dragged.value != null) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.delete) {
      if (event is KeyDownEvent) _remove(current);
      return KeyEventResult.handled;
    }
    final step = _arrows[event.logicalKey];
    if (step == null) return KeyEventResult.ignored;
    final to = widget.images.indexOf(current) + step;
    if (to >= 0 && to < widget.images.length) {
      final keyboard = HardwareKeyboard.instance;
      if (keyboard.isControlPressed || keyboard.isMetaPressed) {
        _move(current, to);
      } else {
        setState(() => _shown = widget.images[to]);
      }
    }
    return KeyEventResult.handled;
  }

  /// Escape during a drag puts the picture back instead of closing the window, and so do its repeats while it is held.
  KeyEventResult _onEscape(KeyEvent event) {
    if (event is KeyDownEvent) {
      _escapeTaken = _dragged.value != null;
      if (_escapeTaken) _cancelDrag();
    }
    return _escapeTaken ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Semantics(
        explicitChildNodes: true,
        // A press outside a text field takes the keyboard off the field and gives it to nothing, after the press here
        // has asked for it. Inside this region the press counts as the field's own, so the pictures get it.
        child: TextFieldTapRegion(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => widget.focusNode.requestFocus(),
            child: DropTarget(
              onDragDone: (details) => widget.onDrop(droppedImages([for (final file in details.files) file.path])),
              child: _body(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final loc = context.loc;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Text(
          loc.t('mods.edit.pictures'),
          style: text.labelMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.textProse),
        ),
        AspectRatio(
          aspectRatio: 4 / 3,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: palette.outline),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: switch (_current) {
                final image? => _large(loc, image),
                null => _empty(context),
              },
            ),
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) => _grid(context, (constraints.maxWidth - _gap * (_columns - 1)) / _columns),
        ),
        Text(
          loc.t(widget.images.length < 2 ? 'mods.edit.pictures_hint_add' : 'mods.edit.pictures_hint_sort'),
          style: text.bodySmall?.copyWith(color: palette.text3),
        ),
      ],
    );
  }

  Widget _large(AppLocalizations loc, EditImage image) {
    final place = _order.indexOf(image);
    return Stack(
      fit: StackFit.expand,
      children: [
        _EditImageView(image, cacheWidth: 480),
        if (place > 0)
          Positioned(
            left: 8,
            bottom: 8,
            child: EditPictureButton(
              icon: Icons.star_outline_rounded,
              label: loc.t('mods.edit.cover_make'),
              showLabel: true,
              onPressed: () => _move(image, 0),
            ),
          ),
        Positioned(
          right: 8,
          bottom: 8,
          child: EditPictureButton(
            icon: Icons.close_rounded,
            label: loc.t('mods.edit.picture_remove', params: {'n': '${place + 1}'}),
            onPressed: () => _remove(image),
          ),
        ),
      ],
    );
  }

  Widget _grid(BuildContext context, double cell) {
    final palette = ZenithPalette.of(context);
    final loc = context.loc;
    final order = _order;
    final slide = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 140);
    Offset cellAt(int place) => Offset((place % _columns).toDouble(), (place ~/ _columns).toDouble()) * (cell + _gap);
    final rows = order.length ~/ _columns + 1;
    return Focus(
      focusNode: _gridFocus,
      canRequestFocus: order.isNotEmpty,
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        child: SizedBox(
          key: _gridKey,
          height: rows * (cell + _gap) - _gap,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (final image in widget.images)
                AnimatedPositioned(
                  key: ObjectKey(image),
                  duration: slide,
                  curve: Curves.easeOut,
                  left: cellAt(order.indexOf(image)).dx,
                  top: cellAt(order.indexOf(image)).dy,
                  width: cell,
                  height: cell,
                  child: ThresholdDraggable<EditImage>(
                    maxSimultaneousDrags: 1,
                    onDragStarted: () => _dragStarted(image),
                    onDragUpdate: (details) => _dragMoved(details.globalPosition, cell),
                    onDragEnd: (_) => _dragEnded(),
                    feedback: ValueListenableBuilder(
                      valueListenable: _dragged,
                      builder: (_, dragged, _) =>
                          dragged == image ? _Lifted(image: image, size: cell) : const SizedBox.shrink(),
                    ),
                    child: _dragged.value == image
                        ? DashedBox.outline(color: pickedFileBorder(palette), radius: 6, child: const SizedBox.expand())
                        : _Thumb(
                            image: image,
                            number: order.indexOf(image) + 1,
                            shown: image == _current,
                            onShow: () => _show(image),
                            onRemove: () => _remove(image),
                          ),
                  ),
                ),
              Positioned(
                left: cellAt(order.length).dx,
                top: cellAt(order.length).dy,
                width: cell,
                height: cell,
                child: KeyboardFocusRing(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                  child: Semantics(
                    button: true,
                    label: loc.t('mods.edit.picture_add'),
                    excludeSemantics: true,
                    onTap: widget.onPick,
                    child: Tooltip(
                      message: loc.t('mods.edit.picture_add'),
                      child: DashedBox(
                        color: palette.edge,
                        radius: 6,
                        width: 1,
                        child: Material(
                          color: Colors.transparent,
                          borderRadius: BorderRadius.circular(6),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: widget.onPick,
                            child: Center(child: Icon(Icons.add_rounded, color: palette.text2)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _empty(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final ground = palette.groundFor(elementToneOf(widget.characterId));
    return DottedGround(
      ground: ground,
      child: Center(
        child: OutlinedInitials(
          nameInitials(widget.modName),
          style: ZenithType.of(context).watermark,
          color: ground.stroke,
        ),
      ),
    );
  }
}

/// A button over the picture shown large: an icon, with [label] beside it or as its tooltip.
class EditPictureButton extends StatelessWidget {
  const EditPictureButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.showLabel = false,
  });

  final IconData icon;
  final String label;
  final bool showLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final style = smallButtonStyle(context, iconOnly: !showLabel).copyWith(
      backgroundColor: WidgetStatePropertyAll(palette.artworkBadge),
      foregroundColor: WidgetStatePropertyAll(palette.onArtwork),
      side: WidgetStatePropertyAll(BorderSide(color: palette.artworkLine)),
    );
    if (showLabel) {
      return OutlinedButton.icon(style: style, onPressed: onPressed, icon: Icon(icon, size: 14), label: Text(label));
    }
    return IconButton(style: style, tooltip: label, onPressed: onPressed, icon: Icon(icon, size: 14));
  }
}

/// A staged picture: a file in the mod folder, a file picked, or pasted bytes.
class _EditImageView extends StatelessWidget {
  const _EditImageView(this.image, {required this.cacheWidth});

  final EditImage image;
  final int cacheWidth;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    Widget broken(BuildContext _, Object _, StackTrace? _) => ColoredBox(
      color: palette.chip,
      child: Center(child: Icon(Icons.broken_image_outlined, color: palette.text3)),
    );
    final bytes = image.pastedBytes;
    if (bytes != null) {
      return Image.memory(
        bytes,
        fit: BoxFit.cover,
        cacheWidth: cacheWidth,
        gaplessPlayback: true,
        errorBuilder: broken,
      );
    }
    return Image.file(
      File(image.existingPath ?? image.pickedPath!),
      fit: BoxFit.cover,
      cacheWidth: cacheWidth,
      gaplessPlayback: true,
      errorBuilder: broken,
    );
  }
}

/// The picture under the pointer while it is dragged.
class _Lifted extends StatelessWidget {
  const _Lifted({required this.image, required this.size});

  final EditImage image;
  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Transform.rotate(
      angle: -2 * math.pi / 180,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          boxShadow: [BoxShadow(color: palette.dialogShadow, offset: const Offset(0, 14), blurRadius: 30)],
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: palette.accent, width: 2),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: _EditImageView(image, cacheWidth: _Thumb.cacheWidth),
        ),
      ),
    );
  }
}

/// One square of the grid: pressing it shows the picture large, which outlines it in the accent. The first says it is
/// the cover. A × shows on hover and takes the picture out; the keyboard has Delete for it.
class _Thumb extends StatefulWidget {
  const _Thumb({
    required this.image,
    required this.number,
    required this.shown,
    required this.onShow,
    required this.onRemove,
  });

  static const int cacheWidth = 240;

  final EditImage image;
  final int number;
  final bool shown;
  final VoidCallback onShow;
  final VoidCallback onRemove;

  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final loc = context.loc;
    final params = {'n': '${widget.number}'};
    final isCover = widget.number == 1;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Semantics(
            button: true,
            selected: widget.shown,
            label: loc.t(isCover ? 'mods.edit.picture_cover' : 'mods.edit.picture', params: params),
            excludeSemantics: true,
            onTap: widget.onShow,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                canRequestFocus: false,
                mouseCursor: SystemMouseCursors.grab,
                borderRadius: BorderRadius.circular(6),
                onTap: widget.onShow,
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    border: widget.shown
                        ? Border.all(color: palette.accent, width: 2)
                        : _hovered
                        ? Border.all(color: palette.check)
                        : null,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: _EditImageView(widget.image, cacheWidth: _Thumb.cacheWidth),
                  ),
                ),
              ),
            ),
          ),
          if (isCover)
            Positioned(
              left: 5,
              right: 5,
              bottom: 5,
              child: IgnorePointer(
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: ExcludeSemantics(
                    child: ZenithBadge(label: loc.t('mods.edit.cover_badge'), tone: palette.badgeOverArt, small: true),
                  ),
                ),
              ),
            ),
          if (_hovered)
            Positioned(
              top: 3,
              right: 3,
              child: Semantics(
                button: true,
                label: loc.t('mods.edit.picture_remove', params: params),
                excludeSemantics: true,
                onTap: widget.onRemove,
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: Material(
                    color: palette.artworkBadge,
                    borderRadius: BorderRadius.circular(4),
                    child: InkWell(
                      canRequestFocus: false,
                      borderRadius: BorderRadius.circular(4),
                      onTap: widget.onRemove,
                      child: Icon(Icons.close_rounded, size: 12, color: palette.onArtwork),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Tracking: where the mod is checked for updates, read from what the mod and the session hold. Its link opens the
/// tracking screen.
class EditTrackingBox extends ConsumerWidget {
  const EditTrackingBox({super.key, required this.mod, required this.onUpdateTracking});

  final ModInfo mod;
  final VoidCallback onUpdateTracking;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = ZenithPalette.of(context);
    final loc = context.loc;
    final text = Theme.of(context).textTheme;
    final type = ZenithType.of(context);
    final origin = mod.origin;
    final (:page, :file) = installedRecord(mod, ref.watch(knownModPagesProvider));
    final named = (origin?.base?.versionConfidence.namesFile ?? false) && file != null;
    final small = text.bodySmall?.copyWith(color: palette.text3);

    final String title;
    final List<InlineSpan> body;
    if (origin?.tracking == OriginTracking.off) {
      title = loc.t('mods.edit.tracking_local_title');
      body = [TextSpan(text: loc.t('mods.edit.tracking_local_body'))];
    } else if (origin?.hasIdentity ?? false) {
      title = loc.t('mods.edit.tracking_name');
      final date = named ? file.dateAdded : null;
      body = named && date != null
          ? placeholderSentence(loc.t('mods.edit.tracking_file'), {
              'file': TextSpan(
                text: fileDisplayName(file),
                style: type.mono.copyWith(color: palette.text3),
              ),
              'date': TextSpan(text: formatResolveDate(date)),
            })
          : [TextSpan(text: loc.t('mods.edit.tracking_plain'))];
    } else {
      title = loc.t('mods.edit.tracking_none_title');
      body = [TextSpan(text: loc.t('mods.edit.tracking_none_body'))];
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Text(
          loc.t('mods.edit.tracking'),
          style: text.labelMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.textProse),
        ),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: palette.card,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: palette.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(
                title,
                style: text.labelLarge?.copyWith(fontWeight: FontWeight.w600, color: palette.text),
              ),
              Text.rich(TextSpan(children: body), style: small),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: ZenithLink(
                  loc.t('mods.context_menu.resolve_origin'),
                  onTap: onUpdateTracking,
                  style: text.bodySmall?.copyWith(color: palette.link),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

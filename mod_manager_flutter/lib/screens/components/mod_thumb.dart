import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../models/character_info.dart';
import '../../services/cover_thumbnail.dart';
import 'character_tile.dart';

/// A mod's cover at list-row size, or its character's dotted ground when it has none.
class ModThumb extends StatefulWidget {
  const ModThumb({
    super.key,
    required this.mod,
    this.width = 44,
    this.height = 28,
    this.radius = 5,
    this.spacing = 6,
    this.bordered = false,
  });

  final ModInfo mod;
  final double width;
  final double height;
  final double radius;

  /// The gap between the dots of the ground a mod with no cover gets.
  final double spacing;

  /// Draws the 1px outline the large thumbnails of a dialog's header carry.
  final bool bordered;

  @override
  State<ModThumb> createState() => _ModThumbState();
}

class _ModThumbState extends State<ModThumb> {
  File? _cover;

  @override
  void initState() {
    super.initState();
    _cover = _find();
  }

  @override
  void didUpdateWidget(ModThumb old) {
    super.didUpdateWidget(old);
    if (old.mod.imagePath != widget.mod.imagePath) _cover = _find();
  }

  File? _find() {
    final path = widget.mod.imagePath;
    return path == null ? null : coverFileFor(path);
  }

  // The cover is drawn over the ground, so a cover that fails to decode leaves the ground showing.
  @override
  Widget build(BuildContext context) => CharacterGroundTile(
        characterId: widget.mod.characterId,
        width: widget.width,
        height: widget.height,
        radius: widget.radius,
        spacing: widget.spacing,
        bordered: widget.bordered,
        child: switch (_cover) {
          final cover? => Image.file(
              cover,
              fit: BoxFit.cover,
              cacheWidth: (widget.width * MediaQuery.devicePixelRatioOf(context)).round(),
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          null => null,
        },
      );
}

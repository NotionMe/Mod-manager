import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../utils/categories.dart';
import '../../utils/zzz_characters.dart';
import 'character_avatar.dart';
import 'zenith_controls.dart' show DottedGround;

export '../../utils/member_names.dart' show libraryGroupName;

/// The element tile for a row of the character list: the agent's attribute, or [ElementTone.neutral] for a
/// category, the Proxies, an agent whose attribute is not announced yet and unassigned mods.
ElementTone elementToneOf(String groupId) => elementToneFor(characterById(groupId)?.attribute);

/// The element tile for an agent of [attribute], or [ElementTone.neutral] for none.
ElementTone elementToneFor(AgentAttribute? attribute) => switch (attribute) {
  AgentAttribute.physical => ElementTone.physical,
  AgentAttribute.fire => ElementTone.fire,
  AgentAttribute.ice => ElementTone.ice,
  AgentAttribute.electric => ElementTone.electric,
  AgentAttribute.ether => ElementTone.ether,
  AgentAttribute.wind => ElementTone.wind,
  AgentAttribute.lumiflux => ElementTone.lumiflux,
  AgentAttribute.genesisFlare => ElementTone.genesisFlare,
  null => ElementTone.neutral,
};

const Map<String, String> _groupInitials = {
  'cat_ui': 'UI',
  'cat_texture': 'TX',
  'cat_audio': 'AU',
  'cat_misc': 'MI',
  unknownCharacterId: '?',
};

/// What a tile with no portrait shows for [groupId].
String groupInitials(String groupId) {
  final fixed = _groupInitials[groupId];
  if (fixed != null) return fixed;
  final character = characterById(groupId);
  return nameInitials(character?.fullName ?? groupId);
}

/// A character's portrait on its element's tile, or their initials when there is no portrait.
///
/// The portrait is a cut-out, so the tile shows through it; a 2px bar in the element's colour runs along the
/// bottom. Initials carry a slanted stripe down the right edge instead.
class CharacterTile extends StatelessWidget {
  const CharacterTile({
    super.key,
    required this.groupId,
    this.size = 36,
    this.radius = 9,
    this.initialsStyle,
    this.shadow = false,
    this.member,
    this.icon,
    this.height,
  });

  /// A roster id, a built-in category id, or [unknownCharacterId].
  final String groupId;
  final double size;
  final double radius;

  /// Defaults to [ZenithType.initials], sized for the 36px tile.
  final TextStyle? initialsStyle;

  /// The drop shadow a large tile casts over the dotted ground behind a character's header.
  final bool shadow;

  /// A member of [groupId]'s agent: its portrait when it has one, else its short label, on the agent's element.
  final CharacterMember? member;

  /// Drawn in place of the portrait or initials, such as the grid of a member row's Everything.
  final IconData? icon;

  /// A tile taller than it is wide, such as first run's All set; square at [size] by default.
  final double? height;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final tone = palette.element(elementToneOf(groupId));
    final member = this.member;
    final icon = this.icon;
    final portrait = icon != null
        ? null
        : member == null
        ? CharacterAvatar.assetPathFor(groupId)
        : CharacterAvatar.memberAssetPathFor(groupId, member.id);

    final Widget content;
    if (portrait != null) {
      content = Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            portrait,
            fit: BoxFit.cover,
            // The face sits in the top half of every portrait.
            alignment: const Alignment(0, -0.5),
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
          Positioned(left: 0, right: 0, bottom: 0, height: 2, child: ColoredBox(color: tone.foreground)),
        ],
      );
    } else {
      content = Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: icon != null
                ? Icon(icon, size: 16, color: tone.foreground)
                : Text(
                    member?.label ?? groupInitials(groupId),
                    style: (initialsStyle ?? ZenithType.of(context).initials).copyWith(color: tone.foreground),
                  ),
          ),
          Positioned(
            right: -size * 0.14,
            top: 0,
            bottom: 0,
            width: size / 4,
            child: Transform(
              transform: Matrix4.skewX(-18 * math.pi / 180),
              alignment: Alignment.center,
              child: ColoredBox(color: tone.foreground.withValues(alpha: 0.55)),
            ),
          ),
        ],
      );
    }

    return Container(
      width: size,
      height: height ?? size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: tone.background,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: shadow
            ? [BoxShadow(color: palette.overlay, blurRadius: 30, offset: const Offset(0, 10))]
            : null,
      ),
      child: content,
    );
  }
}

/// Whether [groupId] is one of the rows under "Other types".
bool isOtherType(String groupId) => isBuiltInCategory(groupId) || groupId == unknownCharacterId;

/// The dotted ground of [characterId]'s element as a [width] by [height] tile with corners of [radius]:
/// what stands in for a mod or page with no image.
/// [child] is drawn over it, and [bordered] adds the outline a question's tile has.
class CharacterGroundTile extends StatelessWidget {
  const CharacterGroundTile({
    super.key,
    required this.characterId,
    required this.width,
    required this.height,
    required this.radius,
    this.spacing = 7,
    this.bordered = false,
    this.child,
  });

  final String? characterId;
  final double width;
  final double height;
  final double radius;

  /// The distance between dots.
  final double spacing;
  final bool bordered;
  final Widget? child;

  @override
  Widget build(BuildContext context) => GroundTile(
    ground: ZenithPalette.of(context).groundFor(elementToneOf(characterId ?? unknownCharacterId)),
    width: width,
    height: height,
    radius: radius,
    spacing: spacing,
    bordered: bordered,
    child: child,
  );
}

/// [ground] as a tile, with [child] over it. [CharacterGroundTile] is the one in a character's element.
class GroundTile extends StatelessWidget {
  const GroundTile({
    super.key,
    required this.ground,
    required this.width,
    required this.height,
    required this.radius,
    this.spacing = 7,
    this.bordered = false,
    this.child,
  });

  final ElementGround ground;
  final double width;
  final double height;
  final double radius;

  /// The distance between dots.
  final double spacing;

  /// Draws the 1px outline a question's tile has.
  final bool bordered;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final dots = DottedGround(ground: ground, spacing: spacing);
    final corners = BorderRadius.circular(radius);
    final tile = ClipRRect(
      borderRadius: corners,
      child: SizedBox(
        width: width,
        height: height,
        child: child == null ? dots : Stack(fit: StackFit.expand, children: [dots, child!]),
      ),
    );
    if (!bordered) return tile;
    return Container(
      foregroundDecoration: BoxDecoration(borderRadius: corners, border: Border.all(color: palette.outline)),
      child: tile,
    );
  }
}

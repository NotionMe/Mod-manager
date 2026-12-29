import 'package:material_ui/material_ui.dart';

import '../../../core/palette.dart';
import '../../../core/type_scale.dart';
import '../../../l10n/app_localizations.dart';
import '../../../utils/member_names.dart';
import '../../../utils/zzz_characters.dart';
import '../character_tile.dart' show elementToneFor;

/// Who of an agent with members a GameBanana mod is for, as a bubble after its character's name: the member's short
/// label ("EL"), or the group mark for the whole agent, on the agent's element (`docs/agent-members.md` §9).
///
/// Nothing for an agent without members. A member the agent doesn't list reads as the whole agent. Hovering names the
/// member or the whole agent; a screen reader hears the character and who, "Sunbringer, Eldreda", so the name it
/// follows is left out of the semantics where they sit together.
class MemberMarker extends StatelessWidget {
  const MemberMarker({
    super.key,
    required this.agent,
    required this.member,
    this.size = defaultSize,
    this.palette,
  });

  /// The agent, given rather than looked up, so any agent can be shown.
  final CharacterData agent;

  /// The member's id, or null for the whole agent.
  final String? member;

  /// The bubble's width and height.
  final double size;

  /// The palette the bubble takes its element colours from, the app's by default. On a cover it is the ink palette,
  /// since what sits on artwork keeps its ink colours on the paper theme too.
  final ZenithPalette? palette;

  /// The bubble on a cover's character badge, 2px inside its 22px height.
  static const double defaultSize = 18;

  /// What a screen reader hears for [agent] and [member]: "Sunbringer, Eldreda", "Sunbringer, all three".
  static String semanticsLabel(AppLocalizations loc, CharacterData agent, String? member) => loc.t(
    'common.members.aria',
    params: {
      'character': agent.fullName,
      'who': agent.member(member)?.name ?? wholeAgentLabel(loc, agent.members.length, inline: true),
    },
  );

  @override
  Widget build(BuildContext context) {
    final members = agent.members;
    if (members.isEmpty) return const SizedBox.shrink();

    final loc = context.loc;
    final tone = (palette ?? ZenithPalette.of(context)).element(elementToneFor(agent.attribute));
    final who = agent.member(member);
    return Semantics(
      container: true,
      label: semanticsLabel(loc, agent, member),
      child: ExcludeSemantics(
        child: Tooltip(
          message: who?.name ?? wholeAgentLabel(loc, members.length),
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: tone.background,
              shape: BoxShape.circle,
              // The board's inset ring: the bubble's ink at 35%.
              border: Border.all(color: tone.foreground.withValues(alpha: 0.35)),
            ),
            alignment: Alignment.center,
            child: who == null
                ? Icon(Icons.group_rounded, size: size * 2 / 3, color: tone.foreground)
                : Text(
                    who.label,
                    maxLines: 1,
                    style: ZenithType.of(context).initialsSmall.copyWith(color: tone.foreground),
                  ),
          ),
        ),
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/member_names.dart';
import '../../utils/zzz_characters.dart';
import 'character_tile.dart';
import 'zenith_controls.dart';

/// What a mod of [agent] changes: the whole agent ("All three"), then each member in roster order, as one row of
/// buttons with their tiles (`docs/agent-members.md` §8). [member] is the picked member's id, null for the whole agent.
///
/// With [answered] false nothing is picked yet, and the row is drawn in the amber "needs a choice" look.
class MemberChoice extends StatelessWidget {
  const MemberChoice({
    super.key,
    required this.agent,
    required this.member,
    required this.onChanged,
    this.answered = true,
  });

  final CharacterData agent;
  final String? member;
  final ValueChanged<String?> onChanged;
  final bool answered;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final initials = ZenithType.of(context).initialsSmall;
    // A record per option, so the whole agent's null is told apart from no pick.
    return ZenithSegments<({String? id})?>(
      semanticLabel: loc.t('common.members.changes'),
      value: answered ? (id: agent.member(member)?.id) : null,
      needsChoice: !answered,
      options: [
        ((id: null), wholeAgentLabel(loc, agent.members.length)),
        for (final m in agent.members) ((id: m.id), m.name),
      ],
      leading: (option) => CharacterTile(
        groupId: agent.id,
        member: agent.member(option?.id),
        size: 20,
        radius: 5,
        initialsStyle: initials,
      ),
      onChanged: (option) => onChanged(option?.id),
    );
  }
}

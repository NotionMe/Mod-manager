import 'package:material_ui/material_ui.dart';

import '../../../core/palette.dart';
import '../../../l10n/app_localizations.dart';
import '../../../utils/marketplace_providers.dart';
import '../../../utils/zzz_characters.dart';
import '../member_step_box.dart';

/// "Show Sunbringer mods for", under the Browse picker's search: Everything, the whole agent with the group mark, and
/// each member GameBanana has a category for, in [agent]'s order (`docs/agent-members.md` §9), as a [MemberStepBox].
/// [member] is the pick now, null for Everything; a pick goes to [onPick].
class MembersStep extends StatelessWidget {
  const MembersStep({
    super.key,
    required this.agent,
    required this.tree,
    required this.character,
    required this.member,
    required this.onPick,
    this.focusNode,
  });

  /// The agent whose members are offered, given rather than looked up, so any agent can be shown.
  final CharacterData agent;
  final CharacterSkinsTree tree;

  /// The agent's GameBanana category, which the title names and under which the member categories are found.
  final MarketplaceCharacter character;
  final MarketplaceMember? member;
  final ValueChanged<MarketplaceMember?> onPick;
  final FocusNode? focusNode;

  /// Whether picking [agent], filed under [agentCategoryId], asks which of its members: it lists members and
  /// GameBanana has member categories under it.
  static bool offered(CharacterData agent, CharacterSkinsTree tree, int agentCategoryId) =>
      agent.members.isNotEmpty && tree.memberCategories(agentCategoryId).isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final categories = tree.memberCategoriesOf(agent, character.id);
    return MemberStepBox<MarketplaceMember?>(
      title: loc.t('marketplace.picker_members_title', params: {'name': character.shownName}),
      options: [
        (
          value: null,
          label: loc.t('library.members.everything'),
          face: Container(
            decoration: BoxDecoration(color: palette.track, shape: BoxShape.circle),
            child: Icon(Icons.grid_view_rounded, size: 12, color: palette.text2),
          ),
        ),
        ...MemberStepBox.agentOptions<MarketplaceMember?>(
          context,
          agent,
          whole: const MarketplaceMember(null, ''),
          member: (m) => switch (categories[m.id]) {
            final category? => MarketplaceMember(category, m.name),
            null => null,
          },
        ),
      ],
      picked: member,
      onPick: onPick,
      focusNode: focusNode,
      margin: const EdgeInsets.fromLTRB(14, 2, 14, 10),
    );
  }
}

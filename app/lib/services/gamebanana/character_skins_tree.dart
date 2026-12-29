import '../../models/gamebanana/gamebanana.dart';
import '../../utils/zzz_characters.dart';
import 'remote_mod_metadata.dart';

/// Where a mod is filed: a roster agent, and the member of it, or null for the whole agent. Or a built-in category,
/// which has no members.
typedef ModFiling = ({String characterId, String? member});

/// Character Skins two levels deep: its children, one per agent, and the children of an agent with members, one per
/// member ("Eldreda Sunbringer" under "Sunbringer").
///
/// A mod is filed by looking up its own category id here, which a profile, a listing and `Mod/Multi` all name
/// (`docs/agent-members.md` §5). An agent maps to the roster by its category name, and a node the roster doesn't know
/// is left out, its member categories with it. A member category maps by name to the agent's member, and one the
/// roster doesn't know files under the whole agent.
class CharacterSkinsTree {
  const CharacterSkinsTree({
    required this._agents,
    required this._membersOf,
  });

  static const empty = CharacterSkinsTree(agents: [], membersOf: {});

  /// Character Skins' children.
  final List<GbCategoryNode> _agents;

  /// The child categories of an agent's category, by that category's id.
  final Map<int, List<GbCategoryNode>> _membersOf;

  static final Expando<_TreeIndex> _indexes = Expando('CharacterSkinsTree index');

  /// The lookups, worked out once per tree: mapping a name to the roster runs a pattern per roster term.
  _TreeIndex get _index => _indexes[this] ??= _TreeIndex(_agents, _membersOf);

  /// The filing of a mod in category [categoryId]: the whole agent for an agent's category, the agent and its member
  /// for a member's, and null for any other category, Character Skins itself included.
  ModFiling? filingOf(int? categoryId) => categoryId == null ? null : _index.filings[categoryId];

  /// The agent's node for an agent's category id or one of its members'.
  GbCategoryNode? agentNodeOf(int? categoryId) => categoryId == null ? null : _index.agentNodes[categoryId];

  /// The category of the agent with roster id [characterId], or null when GameBanana has none.
  int? agentCategoryFor(String characterId) => _index.agentCategories[characterId];

  /// The category of [member] of the agent [characterId], or null when GameBanana has none.
  int? memberCategoryFor(String characterId, String member) => _index.memberCategories[(characterId, member)];

  /// The member categories under the agent category [agentCategoryId], in GameBanana's order.
  List<GbCategoryNode> memberCategories(int agentCategoryId) => _membersOf[agentCategoryId] ?? const [];

  /// The category of each of [agent]'s members under the agent category [agentCategoryId], by member id, matched by
  /// name as a filing is. A member GameBanana has no category for is absent. Takes the agent rather than a roster id,
  /// so it serves any agent it is given.
  Map<String, int> memberCategoriesOf(CharacterData agent, int agentCategoryId) {
    final categories = <String, int>{};
    for (final node in memberCategories(agentCategoryId)) {
      final member = memberNamedIn(agent.members, node.name);
      if (member != null) categories.putIfAbsent(member, () => node.idRow);
    }
    return categories;
  }

  /// The root category [mod] is of, its type: Character Skins for a mod filed under an agent or a member, else
  /// [GbMod.typeCategoryId]. A member mod's profile names the agent as its parent, not the root.
  int? typeIdOf(GbMod mod) =>
      filingOf(mod.displayCategory?.idRow) != null ? kCharacterSkinsCategoryId : mod.typeCategoryId;
}

class _TreeIndex {
  _TreeIndex(List<GbCategoryNode> agents, Map<int, List<GbCategoryNode>> membersOf) {
    for (final agent in agents) {
      final characterId = RemoteModMetadata.characterIdForCategory(agent.name);
      if (characterId == null) continue;
      filings[agent.idRow] = (characterId: characterId, member: null);
      agentNodes[agent.idRow] = agent;
      agentCategories.putIfAbsent(characterId, () => agent.idRow);
      for (final node in membersOf[agent.idRow] ?? const <GbCategoryNode>[]) {
        final member = memberForCategoryName(characterId, node.name);
        filings[node.idRow] = (characterId: characterId, member: member);
        agentNodes[node.idRow] = agent;
        if (member != null) memberCategories.putIfAbsent((characterId, member), () => node.idRow);
      }
    }
  }

  final filings = <int, ModFiling>{};
  final agentNodes = <int, GbCategoryNode>{};
  final agentCategories = <String, int>{};
  final memberCategories = <(String, String), int>{};
}

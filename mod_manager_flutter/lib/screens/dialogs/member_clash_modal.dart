import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../utils/categories.dart';
import '../../utils/member_clash.dart';
import '../../utils/member_names.dart';
import '../../utils/state_providers.dart';
import '../../utils/zzz_characters.dart';
import '../components/character_tile.dart';
import '../components/mod_thumb.dart';
import '../components/zenith_controls.dart' show AccentDiamond;
import '../components/zenith_dialog.dart';

/// What [askMemberClash] came to.
enum MemberClashAnswer {
  /// Nothing switched off covers something else than the mod does, so nothing was asked.
  noClash,
  confirmed,
  declined,

  /// The popup is needed, and there is no page to show it on.
  cannotAsk,

  /// Confirmed, but a write began on the mod while the popup was open, running still or ended. The press runs again
  /// once no write holds the mod, asking again on the library as it is then.
  writeBegan,
}

/// The ask step of every press that turns [mod] on: when turning off [switchOff] of [library] needs the popup
/// ([switchOffAsks]), shows it over [context], or answers [MemberClashAnswer.cannotAsk] when [context] is null or
/// gone. Run inside the press's turn of `libraryTogglesProvider`, which checked for a write on [mod] before it.
///
/// For a move, [mod] is the mod where it lands and [movedFrom] the mod as it is now, and the popup asks "Move".
Future<MemberClashAnswer> askMemberClash(
  BuildContext? context,
  List<ModInfo> library,
  ModInfo mod,
  Set<String> switchOff, {
  ModInfo? movedFrom,
}) async {
  if (!switchOffAsks(mod, library, switchOff)) return MemberClashAnswer.noClash;
  if (context == null || !context.mounted) return MemberClashAnswer.cannotAsk;
  final container = ProviderScope.containerOf(context, listen: false);
  final writesBefore = container.read(modWritesStartedProvider)[mod.id];
  final confirmed = await confirmMemberClash(
    context,
    turningOn: mod,
    switchOff: modsByIds(library, switchOff),
    view: memberClashView(library, mod, switchOff, movedFrom: movedFrom),
    move: movedFrom != null,
  );
  if (!confirmed) return MemberClashAnswer.declined;
  // A write running would race the link, and one that ended may have changed what was asked about.
  final wrote = container.read(modWritesStartedProvider)[mod.id] != writesBefore ||
      container.read(modWritesInProgressProvider).contains(mod.id);
  return wrote ? MemberClashAnswer.writeBegan : MemberClashAnswer.confirmed;
}

/// Asks before [turningOn] turns off [switchOff], mods that cover another of its agent's members than it does
/// (`docs/agent-members.md` §6.1). [view] is what each member wears now and after ([memberClashView]). [move] asks
/// about moving the mod there rather than turning it on. False on Cancel or Escape.
Future<bool> confirmMemberClash(
  BuildContext context, {
  required ModInfo turningOn,
  required List<ModInfo> switchOff,
  required List<MemberLook> view,
  bool move = false,
}) async {
  final agent = characterById(libraryGroupOf(turningOn.characterId));
  // Only an agent that lists members can need the popup.
  if (agent == null) return false;
  return await showDialog<bool>(
        context: context,
        builder: (_) =>
            MemberClashModal(agent: agent, turningOn: turningOn, switchOff: switchOff, view: view, move: move),
      ) ??
      false;
}

/// The popup of [confirmMemberClash]: why the mods go off, a table of each member's look now and after, and the
/// button that names the mod.
class MemberClashModal extends StatelessWidget {
  const MemberClashModal({
    super.key,
    required this.agent,
    required this.turningOn,
    required this.switchOff,
    required this.view,
    this.move = false,
  });

  final CharacterData agent;
  final ModInfo turningOn;
  final List<ModInfo> switchOff;
  final List<MemberLook> view;
  final bool move;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final members = agent.members;
    final whole = wholeAgentLabel(loc, members.length, inline: true);
    final member = members.where((m) => m.id == turningOn.characterMember).firstOrNull;
    final name = {'mod': turningOn.name};

    // A held Space acts once: the palette's Space that opened this popup may still be down, and its repeats would
    // press the focused button.
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) => event is KeyRepeatEvent && event.logicalKey == LogicalKeyboardKey.space
          ? KeyEventResult.handled
          : KeyEventResult.ignored,
      child: ZenithDialog.compact(
        alert: true,
        width: 560,
        leading: ModThumb(mod: turningOn, width: 64, height: 44, radius: 8, spacing: 7, bordered: true),
        title: loc.t(move ? 'library.members.clash_move_title' : 'library.members.clash_title', params: name),
        subtitle: loc.t(
          'library.members.clash_byline',
          params: {'character': agent.fullName, 'who': member?.name ?? whole},
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 18,
          children: [
            Text(_why(loc, member, whole), style: text.bodyMedium?.copyWith(color: palette.textProse, height: 1.6)),
            _table(context, palette),
            Text(
              loc.t('library.members.clash_one_at_a_time', params: {'character': agent.fullName}),
              style: text.bodySmall?.copyWith(color: palette.text2),
            ),
          ],
        ),
        footerStart: Text(
          loc.t('library.members.clash_nothing_deleted'),
          style: text.bodySmall?.copyWith(color: palette.text3),
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(loc.t('mods.dialog.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              loc.t(move ? 'library.members.clash_confirm_move' : 'library.members.clash_confirm', params: name),
            ),
          ),
        ],
      ),
    );
  }

  /// A mod for the whole agent names what it turns off. A member's mod names the mods for the whole agent it turns
  /// off, and the members they leave on their default look.
  String _why(AppLocalizations loc, CharacterMember? member, String whole) {
    if (member == null) {
      return loc.t(
        'library.members.clash_why_whole',
        params: {'mod': turningOn.name, 'whole': whole, 'mods': namesList(loc, [for (final m in switchOff) m.name])},
      );
    }
    final rest = [for (final row in view) if (row.member.id != member.id) row];
    // The members left wearing nothing. When none is, each still wearing a mod of their own that was on before One
    // at a time, the sentence names them all and the table shows what they wear.
    final bare = [for (final row in rest) if (row.after.isEmpty) row.member.name];
    final others = bare.isEmpty ? [for (final row in rest) row.member.name] : bare;
    return loc.t(
      'library.members.clash_why_member',
      params: {
        'other': namesList(loc, [for (final m in switchOff) if (m.characterMember == null) m.name]),
        'whole': whole,
        'member': member.name,
        'others': namesList(loc, others),
      },
    );
  }

  Widget _table(BuildContext context, ZenithPalette palette) {
    final loc = context.loc;
    final caps = ZenithType.of(context).caps.copyWith(color: palette.text3);
    Text head(String key) => Text(loc.t(key).toUpperCase(), style: caps, maxLines: 1, overflow: TextOverflow.ellipsis);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: palette.card,
              border: Border(bottom: BorderSide(color: palette.outline)),
            ),
            child: _ClashColumns(
              character: head('library.members.clash_col_character'),
              now: head('library.members.clash_col_now'),
              after: head('library.members.clash_col_after'),
            ),
          ),
          for (final (i, look) in view.indexed)
            MemberClashRow(agentId: agent.id, look: look, last: i == view.length - 1),
        ],
      ),
    );
  }
}

/// One member's row of the popup's table: who, what they wear now, and what they wear after.
class MemberClashRow extends StatelessWidget {
  const MemberClashRow({super.key, required this.agentId, required this.look, this.last = false});

  final String agentId;
  final MemberLook look;

  /// The last row draws no rule under it, since the table's border closes it.
  final bool last;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final body = Theme.of(context).textTheme.bodyMedium!;
    final defaultLook = Text(
      loc.t('library.members.default_look'),
      style: body.copyWith(color: palette.text3),
      overflow: TextOverflow.ellipsis,
    );
    String names(List<ModInfo> mods) => namesList(loc, [for (final m in mods) m.name]);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: last ? null : BoxDecoration(border: Border(bottom: BorderSide(color: palette.rowDivider))),
      child: _ClashColumns(
        character: Row(
          spacing: 10,
          children: [
            CharacterTile(
              groupId: agentId,
              member: look.member,
              size: 28,
              radius: 7,
              initialsStyle: ZenithType.of(context).initialsCompact,
            ),
            Flexible(
              child: Text(
                look.member.name,
                style: body.copyWith(color: palette.text, fontWeight: FontWeight.w600),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        now: look.now.isEmpty
            ? defaultLook
            : Text(names(look.now), style: body.copyWith(color: palette.textProse), overflow: TextOverflow.ellipsis),
        arrow: Icon(Icons.arrow_forward_rounded, size: 16, color: palette.check),
        after: look.after.isEmpty
            ? defaultLook
            : Row(
                spacing: 8,
                children: [
                  const AccentDiamond(),
                  Flexible(
                    child: Text(
                      names(look.after),
                      style: body.copyWith(color: palette.text, fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// The table's four columns: 150px for the character, the rest shared by now and after around a 20px arrow.
class _ClashColumns extends StatelessWidget {
  const _ClashColumns({required this.character, required this.now, required this.after, this.arrow});

  final Widget character;
  final Widget now;
  final Widget after;
  final Widget? arrow;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 12,
    children: [
      SizedBox(width: 150, child: Align(alignment: Alignment.centerLeft, child: character)),
      Expanded(child: now),
      SizedBox(width: 20, child: arrow),
      Expanded(child: after),
    ],
  );
}

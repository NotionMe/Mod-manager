import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../services/shader_fixes/shader_fixes_service.dart';
import '../../utils/member_names.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../components/network_link_notice.dart';
import '../components/shader_fixes_notices.dart';

// What a bulk action shows while it runs and reports when it ends: All mods' bulk actions and a loadout's Apply.

/// Whether an update, an install into it or a restore is writing [mod]'s folder right now. A bulk action leaves such
/// a mod alone, acts on the rest, and names it ([reportSkippedWhileWriting]), so the user can do it again after.
bool isBeingWritten(ProviderContainer container, ModInfo mod) =>
    container.read(modWritesInProgressProvider).contains(mod.id);

/// Names the mods a bulk action skipped because their folders were being written.
void reportSkippedWhileWriting(AppLocalizations loc, NotificationCenter notify, List<ModInfo> skipped) {
  if (skipped.isEmpty) return;
  notify.warning(
    loc.plural('library.all.skipped_writing_title', skipped.length, params: {'count': '${skipped.length}'}),
    body: loc.t('library.all.skipped_writing_body', params: {'names': skipped.map((m) => m.name).join(', ')}),
    characterId: soleCharacter(skipped),
  );
}

/// The portrait for a report about [mods]: the one mod's character, and none for several.
String? soleCharacter(List<ModInfo> mods) => mods.length == 1 ? mods.single.characterId : null;

/// [mods]' names as a card's body says several subjects: "A", "A and B", or "A, B and 3 more".
String bulkSubjects(AppLocalizations loc, List<ModInfo> mods) => subjectList(loc, [for (final m in mods) m.name]);

/// The Working card a bulk action over [mods] shows while it runs, titled by the counted [key] with [params] beside the count.
/// Null when there is nothing to act on.
NotificationHandle? bulkWorking(
  AppLocalizations loc,
  NotificationCenter notify,
  String key,
  List<ModInfo> mods, {
  Map<String, String> params = const {},
}) =>
    mods.isEmpty
        ? null
        : notify.working(
            loc.plural(key, mods.length, params: {...params, 'count': '${mods.length}'}),
            body: bulkSubjects(loc, mods),
            characterId: soleCharacter(mods),
            progress: 0,
          );

/// Ends a bulk action's Working [card]: as the error naming [failed], under the counted [titleKey], or dismissed when nothing failed.
/// Raised after the action's other notices, so the result is the newest card.
/// [actions] builds the result's buttons from its title and body.
void endBulk(
  AppLocalizations loc,
  NotificationCenter notify,
  NotificationHandle? card, {
  required String titleKey,
  required List<ModInfo> failed,
  List<NotificationAction> Function(String title, String body)? actions,
}) {
  if (failed.isEmpty) {
    card?.dismiss();
    return;
  }
  final title = loc.plural(titleKey, failed.length, params: {'count': '${failed.length}'});
  final body = failed.map((m) => m.name).join(', ');
  final buttons = actions?.call(title, body) ?? const <NotificationAction>[];
  if (card == null) {
    notify.error(title, body: body, characterId: soleCharacter(failed), actions: buttons);
  } else {
    card.update(
      kind: NotificationKind.error,
      title: title,
      body: body,
      characterId: soleCharacter(failed),
      actions: buttons,
    );
  }
}

/// Warns under [title] about the mods bulk Enable's rules leave out (`docs/library-screen.md` §16).
/// [clash] holds, by group id, the ticked mods that clash with another ticked mod under One at a time; [clashKey]'s body names their groups as `{names}`.
/// [othersWear] holds the ticked mods that would take out a mod covering other members; [othersWearKey]'s body names them as `{mods}`.
/// Bulk Enable and Add to loadout both raise it, each with its own title and advice.
void reportLeftOff(
  AppLocalizations loc,
  NotificationCenter notify, {
  required String title,
  required String clashKey,
  required String othersWearKey,
  required Map<String, List<ModInfo>> clash,
  required List<ModInfo> othersWear,
}) {
  if (clash.isNotEmpty) {
    notify.warning(
      title,
      body: loc.t(clashKey, params: {
        'names': clash.keys.map((id) => libraryGroupName(id, loc)).join(', '),
      }),
    );
  }
  if (othersWear.isNotEmpty) {
    notify.warning(
      title,
      body: loc.t(othersWearKey, params: {'mods': bulkSubjects(loc, othersWear)}),
      characterId: soleCharacter(othersWear),
    );
  }
}

/// Reports the mods a bulk enable kept off because their shader files ([refused]) or their links ([onNetwork]) were refused.
/// One notice covers every mod the missing shader folder kept off, since the reason is the same for each.
/// A mod whose shader files are taken gets its own, naming the files and who holds them.
void reportEnableRefusals(
  AppLocalizations loc,
  NotificationCenter notify,
  ProviderContainer container, {
  required List<(ModInfo, ShaderPlacementRefused)> refused,
  required List<ModInfo> onNetwork,
}) {
  final noFolder = [for (final (mod, refusal) in refused) if (refusal.noShaderFolder) mod];
  if (noFolder.length > 1) {
    notify.error(
      loc.t('mods.shader_fixes.no_folder_title'),
      body: loc.t('mods.shader_fixes.no_folder_body_many', params: {'mods': noFolder.map((m) => m.name).join(', ')}),
      actions: [openSettingsAction(loc, container)],
    );
  }
  for (final (mod, refusal) in refused) {
    if (refusal.noShaderFolder && noFolder.length > 1) continue;
    reportShaderRefusal(loc, notify, refusal, characterId: mod.characterId, container: container);
  }
  // One notice for all of them, since the reason is the same for each.
  if (onNetwork.isNotEmpty) reportNetworkLinkRefused(loc, notify, onNetwork.map((m) => m.name));
}

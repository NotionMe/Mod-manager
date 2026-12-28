import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/app_localizations.dart';
import '../../../services/origin_status.dart' show modInfoNeedsAttention;
import '../../../services/palette_search.dart';
import '../../../utils/addon_providers.dart';
import '../../../utils/game_watch.dart';
import '../../../utils/marketplace_providers.dart' show showBrowseFor;
import '../../../utils/member_names.dart';
import '../../../utils/notifications.dart';
import '../../../utils/state_providers.dart';
import '../../../utils/zzz_characters.dart';
import '../../all_mods/all_mods_bulk.dart' show bulkDisable;
import '../../shell/launch_game.dart';
import '../library_actions_host.dart';
import '../mod_switch_press.dart';
import '../update_count_button.dart';

/// The icon an action row of the command palette draws.
IconData paletteActionIcon(PaletteActionKind kind) => switch (kind) {
  PaletteActionKind.turnOnFor => Icons.check_rounded,
  PaletteActionKind.findOnGameBanana => Icons.explore_outlined,
  // The right-click menu's Turn off: the action turns mods off and deletes nothing.
  PaletteActionKind.turnOffFor => Icons.close_rounded,
  PaletteActionKind.checkAll => Icons.sync_rounded,
  PaletteActionKind.updateMods => Icons.arrow_circle_up_outlined,
  PaletteActionKind.launchGame => Icons.play_arrow_rounded,
  PaletteActionKind.showFavorites => Icons.star_outline_rounded,
  PaletteActionKind.showAttention => Icons.help_outline_rounded,
};

/// The global actions in the order the palette lists them (`docs/command-palette.md` §6).
const _globalKinds = [
  PaletteActionKind.checkAll,
  PaletteActionKind.updateMods,
  PaletteActionKind.launchGame,
  PaletteActionKind.showFavorites,
  PaletteActionKind.showAttention,
];

/// Whether the global action [kind] can run now: asked when the list is made and again when it runs.
bool _globalApplies(ProviderContainer container, PaletteActionKind kind) {
  final mods = container.read(ordinaryModsProvider);
  return switch (kind) {
    PaletteActionKind.checkAll =>
      !container.read(libraryCheckRunningProvider) && container.read(bulkUpdateCheckPlanProvider).hasWork,
    PaletteActionKind.updateMods => container.read(modsToUpdateCountProvider) > 0,
    PaletteActionKind.launchGame => container.read(gameStateProvider) == GameState.closed,
    PaletteActionKind.showFavorites => mods.any((m) => m.isFavorite),
    PaletteActionKind.showAttention => mods.any(modInfoNeedsAttention),
    _ => false,
  };
}

/// The global actions that can run now, each with its sentence, in the order the palette lists them.
List<PaletteGlobalAction> paletteGlobalActions(ProviderContainer container, AppLocalizations loc) {
  final updates = container.read(modsToUpdateCountProvider);
  return [
    for (final kind in _globalKinds)
      if (_globalApplies(container, kind))
        PaletteGlobalAction(
          kind: kind,
          label: switch (kind) {
            PaletteActionKind.checkAll => loc.t('library.all.check_all'),
            PaletteActionKind.updateMods => loc.plural('palette.action_update', updates, params: {'count': '$updates'}),
            PaletteActionKind.launchGame => loc.t('shell.launch.button'),
            PaletteActionKind.showFavorites => loc.t('palette.action_show_favorites'),
            _ => loc.t('palette.action_show_attention'),
          },
        ),
  ];
}

/// The sentence of a character's action: [modName] is the mod Turn on names. Short names in the switches' actions,
/// the full one in Find.
String paletteContextualLabel(AppLocalizations loc, ActionEntry action, {String? modName}) {
  final group = action.groupId ?? unknownCharacterId;
  final full = libraryGroupName(group, loc);
  final short = characterById(group)?.displayName ?? full;
  return switch (action.kind) {
    PaletteActionKind.turnOnFor => loc.t(
      'palette.action_turn_on_for',
      params: {'mod': modName ?? '', 'character': short},
    ),
    PaletteActionKind.findOnGameBanana => loc.t('palette.action_find_on_gamebanana', params: {'character': full}),
    _ => loc.t('palette.action_turn_off_for', params: {'character': short}),
  };
}

/// Runs [action] from the host's [context], once the palette has closed. Each runs what its button runs and asks
/// again first whether it applies, since the list stood still while the query did; it does nothing when it no
/// longer does.
Future<void> runPaletteAction(BuildContext context, WidgetRef ref, ActionEntry action) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (_globalKinds.contains(action.kind) && !_globalApplies(container, action.kind)) return;
  switch (action.kind) {
    case PaletteActionKind.turnOnFor:
      final modId = action.modId;
      if (modId == null || container.read(allModsBulkRunningProvider)) return;
      // Named state, not a press: Enter after the mod was turned on with Space leaves it on.
      await setModOn(container, context.notify, context.loc, modId, turnOn: true, askOver: context);
    case PaletteActionKind.findOnGameBanana:
      final groupId = action.groupId;
      if (groupId == null || characterById(groupId) == null) return;
      await showBrowseFor(container, groupId);
    case PaletteActionKind.turnOffFor:
      // Only the mods that were rows, so nothing it turns off was out of sight: not one turned on since.
      final on = [
        for (final mod in container.read(ordinaryModsProvider))
          if (action.shownModIds.contains(mod.id) && mod.isActive) mod,
      ];
      if (on.isEmpty) return;
      // Refused while another bulk action runs or a switch press is landing, as the selection bar's Disable is.
      await runBulkAction(container, () => bulkDisable(context, container, on));
    case PaletteActionKind.checkAll:
      await LibraryActionsHost.of(context).checkForUpdates();
    case PaletteActionKind.updateMods:
      await openUpdateList(context);
    case PaletteActionKind.launchGame:
      await launchGame(context, ref);
    case PaletteActionKind.showFavorites:
      openAllModsFiltered(ref, AllModsFilter.favorites);
    case PaletteActionKind.showAttention:
      openAllModsFiltered(ref, AllModsFilter.needsAttention);
  }
}

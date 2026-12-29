import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/loadout.dart';
import '../../services/loadout_store.dart';
import '../../services/log/logger.dart';
import '../../utils/addon_providers.dart';
import '../../utils/loadout_plan.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../components/zenith_menu.dart';
import 'bulk_report.dart';

final Logger _log = Logger('loadouts');

/// Opens a menu of the stored loadouts at the button [context] belongs to, then adds [selected] to the one picked by bulk Enable's rules (`docs/loadouts.md` §6).
/// Nothing is turned on or off, so it reports its success.
/// Reads the app's [container], so the report comes even once the page is gone.
Future<void> addToLoadout(BuildContext context, ProviderContainer container, List<ModInfo> selected) async {
  final loc = context.loc;
  final notify = context.notify;
  if (container.read(loadoutsProvider).value is LoadoutsUnreadable) {
    _reportUnreadable(loc, notify, container);
    return;
  }
  final stored = storedLoadouts(container.read(loadoutsProvider));
  if (stored == null || stored.isEmpty) return;

  final box = context.findRenderObject()! as RenderBox;
  Loadout? picked;
  await showZenithMenu(
    context,
    title: loc.t('library.all.add_to_loadout'),
    anchor: box.localToGlobal(Offset.zero) & box.size,
    items: [
      for (final loadout in stored)
        ZenithMenuEntry(label: loadout.name, icon: Icons.layers_outlined, onSelected: () => picked = loadout),
    ],
  );
  if (picked case final loadout?) await _add(loc, notify, container, loadout, selected);
}

Future<void> _add(
  AppLocalizations loc,
  NotificationCenter notify,
  ProviderContainer container,
  Loadout picked,
  List<ModInfo> selected,
) async {
  // The loadout as it is now, since the menu was open a while.
  final loadout = storedLoadout(container.read(loadoutsProvider), picked.id) ?? picked;
  final library = container.read(ordinaryModsProvider);
  final plan = planAddToLoadout(
    loadout,
    selected,
    library,
    container.read(oneAtATimeProvider),
    agentsDefault: container.read(oneAtATimeDefaultProvider),
  );
  _log.info('add to loadout', fields: {
    'loadout': loadout.id,
    'added': plan.added.length,
    'removed': plan.removed.length,
    'left_out_clash': plan.leftOutClash.values.fold<int>(0, (sum, mods) => sum + mods.length),
    'left_out_members': plan.leftOutMembers.length,
    'no_uid': plan.noUid.length,
  });

  final result = await container.read(loadoutsProvider.notifier).addMods(loadout.id, plan);
  switch (result) {
    case LoadoutWriteResult.unreadable:
      _reportUnreadable(loc, notify, container);
      return;
    case LoadoutWriteResult.saved:
      break;
    case LoadoutWriteResult.failed || LoadoutWriteResult.nameEmpty || LoadoutWriteResult.nameTaken || LoadoutWriteResult.nothingToUndo:
      notify.error(loc.t('library.all.add_to_loadout_failed_title'), body: loadout.name);
      return;
  }

  // An add that changed the set dropped the Undo kept for the loadout, so the card offering it goes too.
  if (plan.added.isNotEmpty || plan.removed.isNotEmpty) container.read(loadoutUndoCardsProvider)[loadout.id]?.dismiss();

  reportLeftOff(
    loc,
    notify,
    title: loc.t('library.all.add_left_out_title', params: {'loadout': loadout.name}),
    clashKey: 'library.all.add_left_out_body',
    othersWearKey: 'library.all.add_left_out_others',
    clash: plan.leftOutClash,
    othersWear: plan.leftOutMembers,
  );
  if (plan.noUid.isNotEmpty) {
    notify.warning(
      loc.plural('library.all.add_to_loadout_no_id_title', plan.noUid.length, params: {
        'count': '${plan.noUid.length}',
        'loadout': loadout.name,
      }),
      body: bulkSubjects(loc, plan.noUid),
      characterId: soleCharacter(plan.noUid),
    );
  }
  if (plan.removed.isNotEmpty) {
    // Each by the library's name for it now, or as it was saved when the library no longer has it.
    final standIns = standInsOf(plan.removed, library);
    final out = [
      for (final entry in plan.removed)
        (name: standIns[entry.uid]?.name ?? entry.name, characterId: standIns[entry.uid]?.characterId ?? entry.characterId),
    ];
    notify.note(
      loc.t('library.all.add_swapped_out_title', params: {'loadout': loadout.name}),
      body: subjectList(loc, [for (final mod in out) mod.name]),
      // `soleCharacter`'s rule, over entries rather than mods: the one mod's character, and none for several.
      characterId: out.length == 1 ? out.single.characterId : null,
    );
  }
  // Last, so the result is the newest card.
  if (plan.added.isNotEmpty) {
    notify.done(
      loc.plural('library.all.added_to_loadout_title', plan.added.length, params: {'count': '${plan.added.length}'}),
      body: loadout.name,
      characterId: soleCharacter(plan.added),
    );
  } else if (plan.leftOutClash.isEmpty && plan.leftOutMembers.isEmpty && plan.noUid.isEmpty) {
    // Every ticked mod is in the set already, which nothing else on screen would say.
    notify.note(
      loc.t('library.all.add_to_loadout_already_title', params: {'loadout': loadout.name}),
      body: bulkSubjects(loc, selected),
      characterId: soleCharacter(selected),
    );
  }
}

/// The error for a `loadouts.json` that can't be read, naming the file.
void _reportUnreadable(AppLocalizations loc, NotificationCenter notify, ProviderContainer container) =>
    notify.error(loc.t('loadouts.unreadable_title'), body: container.read(loadoutStoreProvider).path);

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/loadout.dart';
import '../../utils/addon_providers.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../components/zenith_controls.dart';
import '../components/zenith_dialog.dart';
import 'loadout_name_dialog.dart' show reportLoadoutWriteFailure;
import 'loadout_rows.dart' show loadoutSummary;

/// Asks, naming [loadout], then deletes it and shows the loadout below it, Vanilla after the last (`docs/loadouts.md` §6).
/// Its Undo card goes too, since the set that Undo would write back goes with the loadout.
Future<void> confirmDeleteLoadout(BuildContext context, Loadout loadout) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final loc = context.loc;
  final notify = context.notify;
  final confirmed = await showDialog<bool>(context: context, builder: (_) => _DeleteLoadoutDialog(loadout: loadout));
  if (confirmed != true) return;

  final stored = storedLoadouts(container.read(loadoutsProvider)) ?? const <Loadout>[];
  final index = stored.indexWhere((l) => l.id == loadout.id);
  final below = index >= 0 && index + 1 < stored.length ? stored[index + 1].id : Loadout.vanillaId;

  final result = await container.read(loadoutsProvider.notifier).delete(loadout.id);
  reportLoadoutWriteFailure(notify, result, title: loc.t('loadouts.delete_failed_title'), body: loadout.name);
  if (result != LoadoutWriteResult.saved) return;
  container.read(loadoutUndoCardsProvider)[loadout.id]?.dismiss();
  container.read(selectedLoadoutProvider.notifier).state = below;
}

/// The question before a delete, in the chrome of a mod's: Cancel has the initial focus, so Enter never deletes.
class _DeleteLoadoutDialog extends ConsumerWidget {
  const _DeleteLoadoutDialog({required this.loadout});

  final Loadout loadout;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    return ZenithDialog.compact(
      alert: true,
      width: 480,
      title: loc.t('loadouts.delete_title', params: {'loadout': loadout.name}),
      subtitle: loadoutSummary(loc, loadout, ref.watch(ordinaryModsProvider)),
      body: Text(
        loc.t('loadouts.delete_body'),
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: palette.textProse, height: 1.6),
      ),
      actions: [
        TextButton(autofocus: true, onPressed: () => Navigator.pop(context, false), child: Text(loc.t('mods.dialog.cancel'))),
        FilledButton.icon(
          style: dangerButtonStyle(context),
          onPressed: () => Navigator.pop(context, true),
          icon: const Icon(Icons.delete_outline_rounded),
          label: Text(loc.t('mods.dialog.delete_confirm')),
        ),
      ],
    );
  }
}

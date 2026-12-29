import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../models/loadout.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';

/// Raises a Note whose Undo writes back the set the change [token] replaced in [loadout], and holds it through [holdUndoCard].
/// The Undo reads [container], so it works once the page is gone.
/// An Undo a later change has replaced is a stale card and says nothing; any other failure raises [undoFailedTitle], with the loadout's name at that moment as its body.
void raiseUndoCard(
  ProviderContainer container,
  NotificationCenter notify,
  AppLocalizations loc,
  Loadout loadout,
  int token, {
  required String title,
  required String body,
  required String undoFailedTitle,
  String? characterId,
}) {
  Future<void> undo() async {
    final result = await container.read(loadoutsProvider.notifier).undo(loadout.id, token);
    if (result == LoadoutWriteResult.saved || result == LoadoutWriteResult.nothingToUndo) return;
    // The loadout may have been renamed since the card was raised.
    final current = storedLoadout(container.read(loadoutsProvider), loadout.id) ?? loadout;
    notify.error(undoFailedTitle, body: current.name, characterId: characterId);
  }

  final card = notify.note(
    title,
    body: body,
    characterId: characterId,
    actions: [undoAction(loc, () => unawaited(undo()))],
  );
  holdUndoCard(container, card, loadout.id, token);
}

/// Makes [card] loadout [id]'s Undo card for the set the change [token] names (`docs/loadouts.md` §4, §6).
/// It dismisses the loadout's earlier Undo card, whose set that change replaced, and forgets the set once [card] is gone.
/// Both taking a character out and saving into a loadout raise their card through it.
void holdUndoCard(ProviderContainer container, NotificationHandle card, String id, int token) {
  final cards = container.read(loadoutUndoCardsProvider);
  final earlier = cards[id];
  cards[id] = card;
  earlier?.dismiss();
  forgetUndoWhenGone(container, card, id, token, onGone: () {
    if (cards[id]?.id == card.id) cards.remove(id);
  });
}

/// Drops the kept set [token] names once [card] leaves the stack, by its close, its clock, its Undo, the cap or a newer card, then calls [onGone].
/// Nothing keeps a card's actions once it leaves, so its Undo can't be pressed after that.
void forgetUndoWhenGone(
  ProviderContainer container,
  NotificationHandle card,
  String id,
  int token, {
  void Function()? onGone,
}) {
  late final ProviderSubscription<List<AppNotification>> subscription;
  void check() {
    if (card.isVisible) return;
    subscription.close();
    unawaited(container.read(loadoutsProvider.notifier).forgetUndo(id, token));
    onGone?.call();
  }

  subscription = container.listen<List<AppNotification>>(notificationsProvider, (_, _) => check());
  check();
}

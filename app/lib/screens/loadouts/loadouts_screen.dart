import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/button_feedback.dart' show KeyboardFocusRing;
import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/loadout.dart';
import '../../utils/addon_providers.dart';
import '../../utils/loadout_plan.dart';
import '../../utils/state_providers.dart';
import '../components/load_failed_notice.dart';
import '../components/zenith_controls.dart';
import '../shell/keycap.dart' show placeholderSentence;
import 'loadout_detail.dart';
import 'loadout_rows.dart' show loadoutSummary;
import 'save_loadout_dialog.dart';

/// The Loadouts page: the saved loadouts and Vanilla down the left, the picked one's detail on the right (`docs/loadouts.md`).
class LoadoutsScreen extends ConsumerWidget {
  const LoadoutsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = ZenithPalette.of(context);
    final read = ref.watch(loadoutsProvider);
    if (read.isLoading && !read.hasValue) return ColoredBox(color: palette.ground);
    final stored = storedLoadouts(read);
    if (stored == null) return const _Unreadable();

    final addonUids = knownAddons(ref.watch(addonsProvider)).uids;
    final loadouts = [
      for (final loadout in stored) withoutAddons(loadout, addonUids),
      Loadout.vanilla(context.loc.t('loadouts.vanilla')),
    ];
    final selectedId = ref.watch(selectedLoadoutProvider);
    final selected = loadouts.firstWhere((l) => l.id == selectedId, orElse: () => loadouts.first);

    return ColoredBox(
      color: palette.ground,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _LoadoutList(loadouts: loadouts, selected: selected),
          Expanded(child: LoadoutDetail(key: ValueKey('detail_${selected.id}'), loadout: selected)),
        ],
      ),
    );
  }
}

class _LoadoutList extends ConsumerWidget {
  const _LoadoutList({required this.loadouts, required this.selected});

  final List<Loadout> loadouts;
  final Loadout selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final loc = context.loc;
    final library = ref.watch(ordinaryModsProvider);
    // Before the first scan the library reads empty, so no card can say Applied yet.
    final scanned = ref.watch(libraryProvider.select((library) => library.hasValue));
    // A save before the first scan, or while a bulk action or a switch press switches mods, would take in a setup that isn't the user's.
    final canSave = scanned && !watchBulkActionBlocked(ref);

    return Container(
      width: 300,
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border(right: BorderSide(color: palette.divider)),
      ),
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: Text(loc.t('navigation.loadouts'), style: ZenithType.of(context).listTitle.copyWith(color: palette.text)),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: Text(loc.t('loadouts.intro'), style: text.bodySmall?.copyWith(color: palette.text3)),
          ),
          for (final loadout in loadouts) ...[
            const SizedBox(height: 10),
            _LoadoutCard(
              key: ValueKey('loadout_${loadout.id}'),
              loadout: loadout,
              library: library,
              scanned: scanned,
              selected: loadout.id == selected.id,
              onTap: () => ref.read(selectedLoadoutProvider.notifier).state = loadout.id,
            ),
          ],
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(alignment: Alignment.centerLeft),
                onPressed: canSave ? () => unawaited(showSaveLoadout(context)) : null,
                icon: const Icon(Icons.add_rounded),
                label: Text(loc.t('loadouts.save_new')),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A loadout in the list: its name, Applied when it matches what is on, and what it holds.
class _LoadoutCard extends StatefulWidget {
  const _LoadoutCard({
    super.key,
    required this.loadout,
    required this.library,
    required this.scanned,
    required this.selected,
    required this.onTap,
  });

  final Loadout loadout;
  final List<ModInfo> library;

  /// Whether the library's first scan has returned, before which the card never reads Applied.
  final bool scanned;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_LoadoutCard> createState() => _LoadoutCardState();
}

class _LoadoutCardState extends State<_LoadoutCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final loc = context.loc;
    final loadout = widget.loadout;
    final applied = widget.scanned && isApplied(loadout, widget.library);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(
        color: widget.selected
            ? Color.lerp(palette.outline, palette.accent, .6)!
            : _hovered
                ? palette.hoverOutline
                : palette.outline,
      ),
    );

    return Semantics(
      button: true,
      selected: widget.selected,
      child: KeyboardFocusRing(
        shape: shape,
        child: Material(
          color: widget.selected ? pickedCardFill(palette, palette.card) : palette.card,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            onHover: (hovered) => setState(() => _hovered = hovered),
            hoverColor: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: [
                  SizedBox(
                    height: 22,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            loadout.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodyMedium?.copyWith(color: palette.text, fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (applied) ZenithBadge(label: loc.t('loadouts.applied'), tone: palette.badgeOn),
                      ],
                    ),
                  ),
                  Text(
                    loadoutSummary(loc, loadout, widget.library),
                    style: text.bodySmall?.copyWith(color: palette.text3),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// In place of the whole page while `loadouts.json` can't be read; nothing that saves is offered.
class _Unreadable extends ConsumerWidget {
  const _Unreadable();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = ZenithPalette.of(context);
    final loc = context.loc;
    final path = ref.watch(loadoutStoreProvider).path;
    return ColoredBox(
      color: palette.ground,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: LoadFailedNotice(
              title: loc.t('loadouts.unreadable_title'),
              message: TextSpan(
                children: placeholderSentence(loc.t('loadouts.unreadable_body'), {
                  'file': TextSpan(text: path, style: ZenithType.of(context).mono.copyWith(color: palette.text2)),
                }),
              ),
              onRetry: () => ref.invalidate(loadoutsProvider),
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/button_working.dart';
import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../utils/addon_providers.dart';
import '../../utils/game_watch.dart';
import '../../utils/state_providers.dart';
import '../../utils/zzz_characters.dart';
import '../components/downloads_button.dart';
import '../components/sidebar_nav_item.dart';
import '../components/zenith_controls.dart' show CapsLabel;
import 'keycap.dart';
import 'launch_game.dart';

/// The sidebar's icon for [destination], which the command palette's Pages group shows too.
IconData destinationIcon(AppDestination destination) => switch (destination) {
  AppDestination.characters => Icons.grid_view_rounded,
  AppDestination.allMods => Icons.format_list_bulleted_rounded,
  AppDestination.updates => Icons.arrow_circle_up_rounded,
  AppDestination.loadouts => Icons.layers_outlined,
  AppDestination.addons => Icons.extension_outlined,
  AppDestination.browse => Icons.explore_outlined,
  AppDestination.settings => Icons.tune_rounded,
};

/// The app's main navigation, down the left of every page.
/// Characters, All mods and Updates are the Library's three views; Loadouts and Addons sit under them.
class AppSidebar extends ConsumerWidget {
  const AppSidebar({super.key});

  static const double width = 216;

  /// Between the sidebar's edges and its rows.
  static const double inset = 10;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = ZenithPalette.of(context);
    final loc = context.loc;
    final destination = ref.watch(destinationProvider);
    final updates = ref.watch(libraryUpdateCountProvider);
    final modCount = ref.watch(ordinaryModsProvider).length;
    // The agents the Characters page lists; the built-in categories are not characters.
    final counts = ref.watch(libraryGroupCountsProvider);
    // Until the first scan returns every agent reads as empty, so the roster stands in.
    final scanned = ref.watch(libraryProvider.select((library) => library.hasValue));
    final characters = ref.watch(hideEmptyCharactersProvider) && scanned
        ? zzzCharacterIds.where((id) => (counts[id]?.mods ?? 0) > 0).length
        : zzzCharactersData.length;
    // The stored loadouts and Vanilla; none until the file is read, and none when it can't be.
    final stored = storedLoadouts(ref.watch(loadoutsProvider));
    final loadouts = stored == null ? null : stored.length + 1;

    final container = ProviderScope.containerOf(context, listen: false);
    // None while nobody knows which mods are addons. One that is being updated keeps its place, though it is off meanwhile.
    ref.watch(modWritesInProgressProvider);
    final addons = ref.watch(addonModsProvider).values;
    final reShadeOn = ref.watch(addonOnProvider(AddonId.reShade)) ?? false;
    final addonsOn = scanned && ref.watch(addonsProvider).hasValue
        ? addons.where((mod) => onAfterWrite(container, mod)).length +
              (reShadeOn ? 1 : 0)
        : null;
    void go(AppDestination to) => ref.read(destinationProvider.notifier).state = to;
    void goToLibrary(AppDestination view) => goToLibraryView(container, view);

    return Container(
      width: width,
      decoration: BoxDecoration(
        color: palette.chrome,
        border: Border(right: BorderSide(color: palette.divider)),
      ),
      // Settings sits at the bottom when there is room, and the whole column scrolls when the window is shorter than it.
      child: CustomScrollView(
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(inset, 14, inset, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 2,
                children: [
                  _SectionLabel(loc.t('navigation.library'), top: 6),
                  SidebarNavItem(
                    icon: destinationIcon(AppDestination.characters),
                    label: loc.t('navigation.characters'),
                    count: characters,
                    selected: destination == AppDestination.characters,
                    onTap: () => goToLibrary(AppDestination.characters),
                  ),
                  SidebarNavItem(
                    icon: destinationIcon(AppDestination.allMods),
                    label: loc.t('navigation.all_mods'),
                    count: scanned ? modCount : null,
                    selected: destination == AppDestination.allMods,
                    onTap: () => goToLibrary(AppDestination.allMods),
                  ),
                  SidebarNavItem(
                    icon: destinationIcon(AppDestination.updates),
                    label: loc.t('navigation.updates'),
                    count: updates > 0 ? updates : null,
                    hot: true,
                    selected: destination == AppDestination.updates,
                    onTap: () => goToLibrary(AppDestination.updates),
                  ),
                  SidebarNavItem(
                    icon: destinationIcon(AppDestination.loadouts),
                    label: loc.t('navigation.loadouts'),
                    count: loadouts,
                    selected: destination == AppDestination.loadouts,
                    onTap: () => go(AppDestination.loadouts),
                  ),
                  SidebarNavItem(
                    icon: destinationIcon(AppDestination.addons),
                    label: loc.t('navigation.addons'),
                    count: addonsOn,
                    selected: destination == AppDestination.addons,
                    onTap: () => go(AppDestination.addons),
                  ),
                  _SectionLabel(loc.t('navigation.gamebanana'), top: 18),
                  SidebarNavItem(
                    icon: destinationIcon(AppDestination.browse),
                    label: loc.t('navigation.browse'),
                    selected: destination == AppDestination.browse,
                    onTap: () => go(AppDestination.browse),
                  ),
                  const DownloadsNavItem(),
                  const Spacer(),
                  const _ZzmiCard(),
                  const SizedBox(height: 8),
                  SidebarNavItem(
                    icon: destinationIcon(AppDestination.settings),
                    label: loc.t('navigation.settings'),
                    selected: destination == AppDestination.settings,
                    onTap: () => openSettings(container),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text, {required this.top});

  final String text;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(12, top, 12, 8),
    child: CapsLabel(text),
  );
}

/// Whether ZZMI is where Settings says, how many mods are on, the F10 reminder, and Launch game.
class _ZzmiCard extends ConsumerWidget {
  const _ZzmiCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final loc = context.loc;
    final found = ref.watch(zzmiFoundProvider).value ?? false;
    final active = ref.watch(ordinaryModsProvider).where((m) => m.isActive).length;
    final game = ref.watch(gameStateProvider);
    final dot = found ? palette.accent : palette.red;
    final secondary = text.bodySmall?.copyWith(color: palette.text2);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            spacing: 8,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: dot,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: dot.withValues(alpha: 0.25), spreadRadius: 3)],
                ),
              ),
              Expanded(
                child: Text(
                  loc.t(found ? 'shell.zzmi.connected' : 'shell.zzmi.missing'),
                  style: text.labelMedium?.copyWith(color: palette.text, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          if (found)
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: '${loc.plural('shell.zzmi.active', active, params: {'count': '$active'})} · '),
                  ...keycapSentence(context, loc.t('shell.zzmi.press_key'), 'F10'),
                ],
              ),
              style: secondary,
            )
          else
            Text(loc.t('shell.zzmi.missing_hint'), style: secondary),
          SizedBox(
            height: 40,
            child: WorkingAction(
              // Its wait outlasts the action, so the button draws it from the game's state and not as working.
              onPressed: game == GameState.closed ? (_) => launchGame(context, ref) : null,
              builder: (context, onPressed) => FilledButton.icon(
                onPressed: onPressed,
                // Off, it says how the game is, so it is a quiet surface to read rather than a faded action.
                style: FilledButton.styleFrom(
                  disabledBackgroundColor: palette.chip,
                  disabledForegroundColor: palette.text2,
                ),
                icon: switch (game) {
                  GameState.closed => const Icon(Icons.play_arrow_rounded, size: 18),
                  GameState.starting => const ZenithSpinner(size: 18),
                  GameState.running => const Icon(Icons.sports_esports_rounded, size: 18),
                },
                label: Text(
                  loc.t(switch (game) {
                    GameState.closed => 'shell.launch.button',
                    GameState.starting => 'shell.launch.starting',
                    GameState.running => 'shell.launch.running',
                  }),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

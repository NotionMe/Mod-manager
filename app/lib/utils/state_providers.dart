import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:path/path.dart' as p;
import '../core/constants.dart';
import '../core/palette.dart';
import '../models/character_info.dart';
import '../services/api_service.dart';
import '../services/app_update_service.dart';
import '../services/bulk_assume_current.dart';
import '../services/bulk_resolution.dart';
import '../models/gamebanana/gb_enums.dart';
import '../models/gamebanana/gb_mod.dart';
import '../services/gamebanana/content_filter.dart';
import '../services/gamebanana/gamebanana_client.dart';
import '../services/backup/retention.dart';
import '../services/backup/snapshot_service.dart';
import '../services/bulk_update_check.dart';
import '../services/download/download_queue.dart' show downloadQueueProvider;
import '../services/download/queue_policy.dart' show layersInRun;
import '../services/download_names.dart';
import '../services/installed_mods_index.dart';
import '../services/loadout_store.dart';
import '../models/loadout.dart';
import '../models/mod_download.dart';
import '../models/mod_origin.dart';
import '../services/log/logger.dart';
import '../services/mod_manager_service.dart';
import '../services/mod_metadata_service.dart';
import '../services/newer_files.dart';
import '../services/origin_status.dart';
import '../services/origin_write.dart';
import '../services/platform_service.dart';
import '../services/platform_service_factory.dart';
import '../services/shader_fixes/zzmi_layout.dart';
import '../services/storage/storage_scanner.dart';
import '../services/update_check.dart';
import '../services/update_check_run.dart';
import '../services/wine_prefixes.dart';
import '../services/writes_in_flight.dart';
import 'addon_providers.dart';
import 'categories.dart';
import 'directory_size.dart';
import 'game_watch.dart';
import 'loadout_plan.dart' show AddToLoadoutPlan, entriesByGroup, entryOf;
import 'member_clash.dart';
import 'member_tabs.dart';
import 'mod_sorting.dart';
import 'notifications.dart' show NotificationHandle;
import 'serial_queue.dart';
import 'zzz_characters.dart';

export '../services/wine_prefixes.dart' show WinePrefixLayout, winePrefixLayoutOf;

final Logger _log = Logger('origin');
final Logger _loadoutsLog = Logger('loadouts');

// The marketplace's own browsing state (query, results, categories, open mod)
// lives in `marketplace_providers.dart` — one screen's session rather than
// app-wide state, and keeping it there is what stops this registry sprawling.
//
// The notification stack lives in `notifications.dart` for the same reason: it
// is one subsystem with its own vocabulary (kinds, repeats, handles), and
// call sites reach it through `context.notify` rather than through a provider.

/// Riverpod's retry, off for the whole app: a load that failed stays failed until the user asks again, since the
/// page that shows it has its own Try again, and GameBanana limits how often it may be asked.
Duration? noProviderRetry(int retryCount, Object error) => null;

/// The library's service: scanning, linking, importing, and the sidecar writes.
///
/// **Every widget reaches it through this**, never through
/// `ApiService.getModManagerService`. The facade only builds the instance; a
/// test hands a widget a library of its own by overriding this one provider
/// (`TempLibrary.overrides`), and there is nothing else to substitute.
final modManagerServiceProvider = FutureProvider<ModManagerService>((ref) async {
  return await ApiService.getModManagerService();
});

/// The production [OriginWriter], for the dialogs that take one as a seam.
///
/// Takes the service's future rather than a `ref`, and resolves it when the
/// writer is called: a `WidgetRef` throws once its widget is gone, and a bulk
/// write can outlive the tab that started it.
OriginWriter originWriterFor(Future<ModManagerService> service) =>
    (modId, update) async => (await service).updateModOrigin(modId, update);

/// The production [OriginReader], built the same way as [originWriterFor].
OriginReader originReaderFor(Future<ModManagerService> service) =>
    (modName) async => (await service).readModOrigin(modName);

/// The GameBanana API client (browse / search / mod detail).
///
/// Deliberately **not** hung off `ApiService`, despite that being the usual
/// entry point for screens: `ApiService` is a static facade over singletons,
/// and a static singleton cannot take an injected HTTP transport — which is the
/// whole point of the seam that lets this layer be tested offline. A provider
/// gives the same single shared instance with a real disposal hook.
///
/// Screens should read this rather than constructing a client, so the response
/// cache is shared across the results grid and the detail view.
final gameBananaClientProvider = Provider<GameBananaClient>((ref) {
  final client = GameBananaClient();
  ref.onDispose(client.close);
  return client;
});

// `downloadQueueProvider` and `downloadServiceProvider` live in
// `services/download/download_queue.dart`, for the same reason the notification
// stack lives in `notifications.dart`. The Storage section's providers live in
// `services/storage/storage_providers.dart` on the same terms — they are one
// feature's state, and holding them here would pull the whole storage service
// graph into this file's imports.

/// The library: every mod, once each, flat.
///
/// **The root everything else about the library derives from, and it belongs to
/// no screen.** The pages are keyed children of an `AnimatedSwitcher` with no
/// keep-alive, so the Library page's `State` is *disposed* the moment the user
/// looks at the marketplace. A library owned by that page would be as old as
/// the last visit to it for as long as the user is anywhere else — and the mods
/// missing from it would be exactly the ones just installed, which is when a
/// question about the library is most likely to be asked.
///
/// So the scan lives here. Anything that needs the library reads this: cached
/// while it is good, awaited when it is cold, and refreshed by whoever changes
/// the folder. A scan is cheap enough that a refresh is not something to design
/// around (measured in `docs/app-architecture.md` §3).
///
/// The Library's character list is derived from this ([libraryGroupCountsProvider],
/// [currentCharacterSkinsProvider]), so it follows a change made on any page.
final libraryProvider =
    AsyncNotifierProvider<LibraryNotifier, List<ModInfo>>(LibraryNotifier.new);

/// Reads the library from disk, and holds what it read.
class LibraryNotifier extends AsyncNotifier<List<ModInfo>> {
  /// The scan currently walking the folder, if any.
  ///
  /// **One walk at a time, whoever asked for it.** The first read of this
  /// provider starts a scan, and at launch that read comes from above the pages
  /// — the bulk update check's plan reads the library — while the Library page
  /// mounts a moment later and asks for one of its own. Two walks of the same
  /// folder at the same moment produce one answer between them, and the second
  /// publish tears the grid down to rebuild it identically.
  Future<List<ModInfo>>? _inFlight;

  /// Bumped by every edit ([put]) and every build.
  ///
  /// A rename or a delete knows exactly what it did, and a build follows an invalidate, made after a change to the
  /// folder. A walk that was already running when either happened is the **older** answer, whichever finishes last.
  int _generation = 0;

  @override
  FutureOr<List<ModInfo>> build() => _walkUntilCurrent(++_generation);

  /// Walks the folder until a walk ends with no edit or build having come in since [generation], and answers with
  /// that walk. A walk something came in during is walked again, failed or not: what came in is newer than what it
  /// read, but may not be all that changed. Ends once the edits stop, one walk after the last.
  Future<List<ModInfo>> _walkUntilCurrent(int generation) async {
    while (true) {
      try {
        final scanned = await _track(_scan());
        if (_generation == generation) return scanned;
      } catch (_) {
        if (_generation == generation) rethrow;
      }
      generation = _generation;
    }
  }

  /// Marks [scan] as the walk in progress, and unmarks it when it ends.
  Future<List<ModInfo>> _track(Future<List<ModInfo>> scan) {
    _inFlight = scan;
    unawaited(scan.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
      if (identical(_inFlight, scan)) _inFlight = null;
    }));
    return scan;
  }

  /// Reads the library again.
  ///
  /// **Keeps the list it already has when the scan finds it unchanged**, so the
  /// grid is not torn down and rebuilt by a rescan that changed one mod or
  /// nothing at all. The comparison is [ModInfo]'s own value equality, so a
  /// field is covered by being a field: a hand-written field list misses one,
  /// and the symptom is a card showing an old answer with nothing thrown.
  /// **A scan already in progress is joined** rather than walked beside, and
  /// once it is published this call walks once more, since that scan may have
  /// read the folder before the caller's change. It returns once the answer is
  /// *published*, because the caller's next act is to read the library.
  Future<void> rescan() async {
    try {
      await _rescan();
    } finally {
      ref.read(libraryScansProvider.notifier).state++;
    }
  }

  Future<void> _rescan() async {
    if (_inFlight case final running?) {
      await _published(running);
      // The walk joined may have read the folder before the caller's change, so a walk that starts after it follows:
      // one another caller already started, or this one's own. A walk that finds nothing changed publishes nothing.
      var later = _inFlight;
      if (later != null) {
        // The other caller's walk is walked again when an edit overtakes it, and only the last one is published.
        while (later != null) {
          await _published(later);
          later = _inFlight;
        }
        return;
      }
    }
    await _walk();
  }

  /// Waits for [scan] and what comes of it, failed or not.
  Future<void> _published(Future<List<ModInfo>> scan) async {
    await scan.then<void>((_) {}, onError: (Object _) {});
    await future.then<void>((_) {}, onError: (Object _) {});
  }

  /// Reads the folder as it is once the edits made meanwhile stop, and publishes it when it differs.
  Future<void> _walk() async {
    try {
      final scanned = await _walkUntilCurrent(_generation);
      final current = state.value;
      if (current == null || !listEquals(current, scanned)) {
        state = AsyncValue.data(scanned);
      }
    } catch (e, stack) {
      state = AsyncValue.error(e, stack);
    }
  }

  /// Replaces the library with a list built in memory.
  ///
  /// For a change whose effect on the library is already known — a rename, an
  /// edit, a favourite, a delete — where a rescan would walk every folder to
  /// learn what the caller just did.
  void put(List<ModInfo> mods) {
    _generation++;
    state = AsyncValue.data(mods);
  }

  Future<List<ModInfo>> _scan() async {
    final scanned = await ApiService.getMods();
    final configService = await ApiService.getConfigService();
    final favourites = configService.favoriteMods.toSet();

    // The character is what the service resolved (in-folder metadata, then the
    // legacy config tag), never a guess from the name: "Zhao Nicole" reads as
    // Nicole, and a mod the user filed under Unassigned must stay there. An
    // import detects and saves a character once, where the user sees it.
    final mods = [
      for (final mod in scanned) mod.copyWith(isFavorite: favourites.contains(mod.id)),
    ];

    await configService.cleanupInvalidTags([for (final mod in mods) mod.id]);

    final modManagerService = await ref.read(modManagerServiceProvider.future);
    return modManagerService.enrichModsWithKeybinds(mods);
  }
}

/// Bumped when a [LibraryNotifier.rescan] ends, whether or not it changed the library.
final libraryScansProvider = StateProvider<int>((ref) => 0);

/// Where a drop, a paste or Add mod files its new mods, read when it was made: the character, or null to work it out from each name,
/// and for an agent with members its page and the tile or tab (`docs/importing-mods.md` §2).
typedef ImportPlace = ({String? character, String? page, MemberTab? tab});

/// What one drop, paste or Add mod brought, folders and archives, and where it goes.
typedef ImportRequest = ({List<String> paths, ImportPlace place});

/// The imports not finished yet, the running one first. `ImportHost` runs them one at a time.
final importQueueProvider = NotifierProvider<ImportQueue, List<ImportRequest>>(ImportQueue.new);

class ImportQueue extends Notifier<List<ImportRequest>> {
  @override
  List<ImportRequest> build() => const [];

  void add(ImportRequest request) => state = [...state, request];

  /// Takes the running one off, once it has ended.
  void finishRunning() {
    if (ref.mounted) state = state.sublist(1);
  }
}

/// What the local library already has, keyed by remote identity.
///
/// Derived from [libraryProvider], so a mod installed from the marketplace is
/// badged as installed on the surface the user is looking at rather than after
/// their next visit to the Library — the one moment they cannot see the badge.
/// Building the index over an already-scanned list is **under 1 ms**.
///
/// Read it as `value ?? InstalledModsIndex.empty`: while it loads, "nothing
/// is known to be installed" renders no badge, which is the right way to be wrong.
final installedModsIndexProvider =
    FutureProvider<InstalledModsIndex>((ref) async {
  return InstalledModsIndex.fromMods(await ref.watch(libraryProvider.future));
});

/// The pages the sidebar switches between. [characters], [allMods] and [updates] are the Library's three views, one
/// page that stays mounted between them.
enum AppDestination { characters, allMods, updates, loadouts, addons, browse, settings }

/// The sections of the Settings page, in the order its side list shows them. Every section but [storage] and [about]
/// shares one scrolling page that the list scrolls to; those two each take the page's whole width.
enum SettingsSection { folders, launching, mods, gamebanana, storage, appearance, about }

/// The Settings section in view, or being asked for: a card's Open Settings sets it before it sets
/// [destinationProvider], and the page scrolls to it.
final settingsSectionProvider = StateProvider<SettingsSection>((ref) => SettingsSection.folders);

/// The page the main area shows. Its pages are keyed `AnimatedSwitcher` children
/// with no keep-alive, so the page left behind is disposed.
final destinationProvider = StateProvider<AppDestination>((ref) => AppDestination.characters);

/// Raised by one to ask the sidebar's Downloads row to open its panel, such as from a card's Open Downloads. A count
/// rather than a flag, so asking twice opens it twice; the row is the only listener, and with no sidebar on screen
/// nothing happens.
final downloadsPanelRequestProvider = StateProvider<int>((ref) => 0);

/// Raised by one to ask the Downloads panel to close, such as by a waiting download's Open mod page, which shows the
/// mod's page in Browse behind it. A count, as [downloadsPanelRequestProvider] is.
final downloadsPanelCloseRequestProvider = StateProvider<int>((ref) => 0);

/// Whether [destination] is one of the Library's views.
bool isLibraryView(AppDestination destination) =>
    destination == AppDestination.characters ||
    destination == AppDestination.allMods ||
    destination == AppDestination.updates;

/// Whether the Updates page's Can't be checked section is folded, for the session.
final updatesCantCheckHiddenProvider = StateProvider<bool>((ref) => false);

/// The mods the Updates page's last "Mark all as current" wrote, for its Undo, until the app closes. Null when there
/// is none to show, or it was undone.
final lastMarkingProvider = StateProvider<List<MarkedAsCurrent>?>((ref) => null);

/// Raised by one to ask the command palette's host to open the palette, or to close it when it is open, as Ctrl K
/// does: the title bar's search field raises it. A count, as [downloadsPanelRequestProvider] is.
final commandPaletteRequestProvider = StateProvider<int>((ref) => 0);

/// Whether the window was asked to close and waits for a write to end first (`docs/downloads.md` §10).
final appClosingProvider = StateProvider<bool>((ref) => false);

/// The one tag the All mods table is narrowed to, or null for none (`docs/command-palette.md` §8). Compared trimmed
/// and without regard to case.
final allModsTagProvider = StateProvider<String?>((ref) => null);

/// Opens the All mods table on [filter] alone: no search, no folded group and no mod's page left from before, so it
/// shows every mod the filter keeps. Narrowed to [tag] when given; any tag set before is cleared otherwise.
void openAllModsFiltered(WidgetRef ref, AllModsFilter filter, {String? tag}) {
  ref.read(allModsFilterProvider.notifier).state = filter;
  ref.read(allModsTagProvider.notifier).state = tag;
  ref.read(allModsSearchProvider.notifier).state = '';
  ref.read(allModsCollapsedProvider.notifier).state = const {};
  ref.read(openModPageProvider.notifier).state = null;
  ref.read(destinationProvider.notifier).state = AppDestination.allMods;
}

/// What [showModInCharacters] could do.
enum ShowModResult {
  /// The Characters view is on the mod, its details panel open. For an addon, the Addons page is on its card.
  shown,

  /// The library was read and has no such mod. Nothing changed on screen.
  notInLibrary,

  /// The library couldn't be read. The Characters view is open, showing the scan's error and its Try again.
  unreadable,
}

/// Opens the Library's Characters view on [modId]: its character's row, with its details panel open. For an agent
/// with members, the tab on screen stays when it shows the mod, and the mod's own tab opens when it doesn't.
///
/// Decided on a finished read: while a scan runs, such as the one an install starts, the list in hand predates the
/// mod, so this waits for the scan rather than calling the mod gone. A failed scan keeps the list from before it as
/// its value, so the error is asked about before the list is: a mod missing from that list may well be there. Takes
/// a container rather than a ref, since a notification's action outlives the widget that raised it.
///
/// An addon isn't in the Library's views, so for one this opens the Addons page.
Future<ShowModResult> showModInCharacters(ProviderContainer container, String modId) async {
  await libraryReadEnded(container);
  final library = container.read(libraryProvider);
  if (library.hasError || !library.hasValue) {
    container.read(openModPageProvider.notifier).state = null;
    container.read(destinationProvider.notifier).state = AppDestination.characters;
    return ShowModResult.unreadable;
  }
  final mod = library.requireValue.where((m) => m.id == modId).firstOrNull;
  if (mod == null) return ShowModResult.notInLibrary;
  if (addonOfMod(container, mod.id) case final id?) {
    openAddon(container, id);
    return ShowModResult.shown;
  }
  container.read(openModPageProvider.notifier).state = null;
  _selectMod(container, mod);
  container.read(destinationProvider.notifier).state = AppDestination.characters;
  return ShowModResult.shown;
}

/// Puts [mod]'s character on screen with [mod] selected. For an agent with members, the tab on screen stays when it
/// shows the mod, and the mod's own tab opens when it doesn't.
void _selectMod(ProviderContainer container, ModInfo mod) {
  final group = libraryGroupOf(mod.characterId);
  container.read(selectedCharacterIdProvider.notifier).state = group;
  if (container.read(currentMemberTabProvider) case final tab? when !tab.shows(mod)) {
    pickMemberTab(container, group, MemberTab.of(mod));
  }
  container.read(selectedModIdProvider.notifier).state = mod.id;
}

/// Opens [mod]'s page on Overview, over the Library view on screen, or over Characters from any other page. Its
/// character is on screen and it is selected, so Back lands on it with its details panel open; for an agent with
/// members, the mod's own tab opens when the tab on screen doesn't show it, as [showModInCharacters] does.
///
/// An addon has no page of its own, so for one this opens the Addons page.
void showModPage(ProviderContainer container, ModInfo mod) {
  if (addonOfMod(container, mod.id) case final id?) return openAddon(container, id);
  _selectMod(container, mod);
  container.read(openModPageProvider.notifier).state = ModPageRequest(mod.id, pageKey: mod.uid ?? mod.id);
  if (!isLibraryView(container.read(destinationProvider))) {
    container.read(destinationProvider.notifier).state = AppDestination.characters;
  }
}

/// What the app holds about [modId] outside the mod list once it is deleted: the selection, an open page, a tick in
/// All mods (or a mod installed later under the same name would come in ticked) and the cached set of mods with saved
/// versions, which is stale when they went too.
///
/// A mod that became an addon is gone from the mod screens in the same way.
void forgetDeletedMod(ProviderContainer container, String modId) {
  final selected = container.read(selectedModIdProvider.notifier);
  if (selected.state == modId) selected.state = null;
  final page = container.read(openModPageProvider.notifier);
  if (page.state?.modId == modId) page.state = null;
  final ticked = container.read(allModsSelectionProvider.notifier);
  if (ticked.state.contains(modId)) ticked.state = ticked.state.difference({modId});
  container.invalidate(modBackupsProvider);
}

/// Goes to the Library's [view] as the sidebar's row does: picked while on the Library it closes a mod's page, as the
/// page's own Back does; picked from another page it returns to whatever the Library showed, a mod's page included.
void goToLibraryView(ProviderContainer container, AppDestination view) {
  if (isLibraryView(container.read(destinationProvider))) container.read(openModPageProvider.notifier).state = null;
  container.read(destinationProvider.notifier).state = view;
}

/// Opens Settings on [section], its first unless told otherwise.
void openSettings(ProviderContainer container, [SettingsSection section = SettingsSection.folders]) {
  container.read(settingsSectionProvider.notifier).state = section;
  container.read(destinationProvider.notifier).state = AppDestination.settings;
}

/// Every mod in the library, once each — as far as a synchronous reader is
/// concerned.
///
/// The library itself is [libraryProvider]; this is the plain-list view of it
/// for the widgets and derived providers that cannot await, and it is **empty
/// while the first scan is still running**. Anything that must not mistake "not
/// read yet" for "nothing installed" — a modal deciding what to offer, most
/// obviously — awaits `libraryProvider.future` instead.
///
/// Anything asking a question about the whole library wants this rather than
/// [currentCharacterSkinsProvider], which is one tab's worth.
/// Addons are in it. Whatever shows, counts, switches or updates mods reads [ordinaryModsProvider], which leaves them out.
final modsProvider = Provider<List<ModInfo>>((ref) {
  return ref.watch(libraryProvider).value ?? const <ModInfo>[];
});

/// How many mods one row of the Library's character list holds, how many are on, and how many the last check
/// flagged.
@immutable
class LibraryGroupCounts {
  const LibraryGroupCounts({this.mods = 0, this.active = 0, this.updates = 0});

  final int mods;
  final int active;
  final int updates;

  static const LibraryGroupCounts empty = LibraryGroupCounts();
}

/// Every row of the character list's counts, keyed by [libraryGroupOf]. A row with no mods is absent.
final libraryGroupCountsProvider = Provider<Map<String, LibraryGroupCounts>>((ref) {
  final checks = ref.watch(modUpdateChecksProvider);
  final counts = <String, ({int mods, int active, int updates})>{};
  for (final mod in ref.watch(ordinaryModsProvider)) {
    final group = libraryGroupOf(mod.characterId);
    final c = counts[group] ?? (mods: 0, active: 0, updates: 0);
    counts[group] = (
      mods: c.mods + 1,
      active: c.active + (mod.isActive ? 1 : 0),
      updates: c.updates + ((checks[mod.id]?.hasUpdate ?? false) ? 1 : 0),
    );
  }
  return {
    for (final e in counts.entries)
      e.key: LibraryGroupCounts(mods: e.value.mods, active: e.value.active, updates: e.value.updates),
  };
});

/// The row of the character list the user picked, or null before they have picked one.
final selectedCharacterIdProvider = StateProvider<String?>((ref) => null);

/// Whether [selectedCharacterIdProvider] holds the user's own click on a row, rather than the page the app shows
/// before one. A drop or paste is filed under a character only when it does (`docs/library-screen.md` §3).
final characterPickedByUserProvider = StateProvider<bool>((ref) => false);

/// The character list row on screen: the one picked, or else the first agent with a mod, the first category with
/// one, Unassigned if it has one, and the first agent when the library is empty.
///
/// Held by id and above the page, so it survives a page switch and a group gaining or losing its last mod.
final currentCharacterIdProvider = Provider<String>((ref) {
  final picked = ref.watch(selectedCharacterIdProvider);
  if (picked != null) return picked;
  final counts = ref.watch(libraryGroupCountsProvider);
  return libraryGroupIds.firstWhere((id) => counts.containsKey(id), orElse: () => zzzCharacterIds.first);
});

/// The mods filed under the character list row on screen.
final currentCharacterSkinsProvider = Provider<List<ModInfo>>((ref) {
  final current = ref.watch(currentCharacterIdProvider);
  return [
    for (final mod in ref.watch(ordinaryModsProvider))
      if (libraryGroupOf(mod.characterId) == current) mod,
  ];
});

/// The tab picked last on each agent with members, by agent id, for the session (`docs/library-screen.md` §18).
final memberTabsProvider = StateProvider<Map<String, MemberTab>>((ref) => const {});

/// The tab on screen for the character list row on screen: the one picked last for that agent, or Everything the
/// first time and for a remembered member the roster no longer lists. Null for a row without members.
final currentMemberTabProvider = Provider<MemberTab?>((ref) {
  final group = ref.watch(currentCharacterIdProvider);
  final members = membersOf(group);
  if (members.isEmpty) return null;
  final picked = ref.watch(memberTabsProvider)[group];
  if (picked == null) return const MemberTab.everything();
  if (picked.kind == MemberTabKind.member && memberOf(group, picked.member) == null) {
    return const MemberTab.everything();
  }
  return picked;
});

/// Remembers [tab] as the one on screen for [characterId]'s agent.
void pickMemberTab(ProviderContainer container, String characterId, MemberTab tab) {
  final tabs = container.read(memberTabsProvider.notifier);
  tabs.state = {...tabs.state, libraryGroupOf(characterId): tab};
}

/// The mods of the row on screen that its tab shows: [currentCharacterSkinsProvider], narrowed by the tab of an
/// agent with members. The grid's chips count and filter inside it.
final currentTabModsProvider = Provider<List<ModInfo>>((ref) {
  final skins = ref.watch(currentCharacterSkinsProvider);
  final tab = ref.watch(currentMemberTabProvider);
  if (tab == null || tab.kind == MemberTabKind.everything) return skins;
  return [for (final mod in skins) if (tab.shows(mod)) mod];
});

/// The tiles of the agent on screen: Everything, the whole agent, then each member in roster order. Empty for a row
/// without members.
final memberTilesProvider = Provider<List<MemberTile>>((ref) {
  return memberTiles(
    ref.watch(currentCharacterSkinsProvider),
    membersOf(ref.watch(currentCharacterIdProvider)),
    ref.watch(modUpdateChecksProvider),
  );
});

/// The ids of the off mods of the agent on screen whose turn-on would ask first ([switchOffAsks]), with One at a
/// time, its default and the writes running as a press would read them.
final asksFirstProvider = Provider<Set<String>>((ref) {
  if (membersOf(ref.watch(currentCharacterIdProvider)).isEmpty) return const {};
  final library = ref.watch(ordinaryModsProvider);
  return {
    for (final mod in ref.watch(currentCharacterSkinsProvider))
      if (!mod.isActive && switchOffAsks(mod, library, _switchOff(ref.watch, library, mod))) mod.id,
  };
});

/// How much a mod's own files take, its sidecar left out as the Storage section leaves it out of Mods
/// (`docs/disk-usage.md`). Null while there is no library to look in.
///
/// Measured on demand for the mods on screen, off the UI isolate, and again when the mod changes; a walk is
/// about half a millisecond per mod. Apparent size, like every other number the app shows.
final modSizeProvider = FutureProvider.autoDispose.family<DirSize?, String>((ref, modId) async {
  // Watched so an update or a restore, which reach the library as a changed mod, measure it again.
  ref.watch(modsProvider.select((mods) => mods.where((m) => m.id == modId).firstOrNull));
  final library = ref.watch(modsPathProvider);
  if (library.isEmpty) return null;
  final folder = p.join(library, modId);
  return measureDirectory(folder, excludePaths: {p.join(folder, AppConstants.modMetadataDirName)});
});

/// Every mod's own files in bytes, by folder id, from one walk of the library (`docs/library-screen.md` §16).
///
/// For the All mods table, which shows every mod's size and their total at once: one walk off the UI isolate
/// rather than an isolate per mod. Walked again when a mod is added, removed or its origin changes, as an update or
/// a restore changes it; a toggle or a favourite changes neither, so it walks nothing.
final librarySizesProvider = FutureProvider<Map<String, int>>((ref) async {
  ref.watch(modsProvider.select((mods) => Object.hashAll([for (final m in mods) Object.hash(m.id, m.origin)])));
  final library = ref.watch(modsPathProvider);
  if (library.isEmpty) return const {};
  final sizes = await Isolate.run(() => measureLibrarySync(library));
  return {for (final size in sizes) if (!size.isLink) size.name: size.ownBytes};
});

/// The links in ZZMI's mods folder whose target folder is missing and whose name is no mod in the library: the All
/// mods table's Folder missing rows (`docs/library-screen.md` §16).
///
/// Read again after every scan, a scan that finds the library unchanged too: a drive coming back or going away changes
/// only the links. Never written: such a link is not removed or offered for removal, since it works again once its
/// folder is back.
final deadModLinksProvider = FutureProvider<List<DeadModLink>>((ref) async {
  ref.watch(libraryScansProvider);
  final folder = ref.watch(linksFolderProvider);
  final library = ref.watch(libraryProvider);
  if (folder == null || !library.hasValue) return const [];
  final names = {for (final mod in library.value!) mod.id};
  final dead = await PlatformServiceFactory.getInstance().listDeadModLinks(folder);
  return [for (final link in dead) if (!names.contains(link.name)) link];
});

/// What the All mods table shows. One at a time, like the chips that set it.
enum AllModsFilter { all, active, off, updates, folderMissing, favorites, needsAttention }

final allModsFilterProvider = StateProvider<AllModsFilter>((ref) => AllModsFilter.all);

/// The All mods table's search text.
final allModsSearchProvider = StateProvider<String>((ref) => '');

/// The All mods table's sortable columns.
enum AllModsColumn { name, character, status, updates, size, added }

/// The column the All mods table is sorted by, and which way.
@immutable
class AllModsSort {
  const AllModsSort(this.column, {required this.descending});

  /// The order with no column picked: newest added first, as the character view's default sort.
  static const AllModsSort byDefault = AllModsSort(AllModsColumn.added, descending: true);

  final AllModsColumn column;
  final bool descending;

  /// Which way [column] runs when first picked: names A to Z, Active before Off, updates by need (Newer file first),
  /// numbers and dates largest and newest first.
  static bool startsDescending(AllModsColumn column) =>
      !{AllModsColumn.name, AllModsColumn.character, AllModsColumn.status, AllModsColumn.updates}.contains(column);

  /// What pressing [column]'s heading does to [current]: picks it in its natural direction, then reverses it, then
  /// clears the sort.
  static AllModsSort? next(AllModsSort? current, AllModsColumn column) {
    final natural = startsDescending(column);
    if (current == null || current.column != column) return AllModsSort(column, descending: natural);
    if (current.descending == natural) return AllModsSort(column, descending: !natural);
    return null;
  }

  @override
  bool operator ==(Object other) => other is AllModsSort && other.column == column && other.descending == descending;

  @override
  int get hashCode => Object.hash(column, descending);
}

/// The column the user sorted the All mods table by, or null for its default order, [AllModsSort.byDefault].
final allModsSortProvider = StateProvider<AllModsSort?>((ref) => null);

/// How the All mods table groups its rows. By status is the Status column's sort.
enum AllModsGrouping { none, character }

final allModsGroupingProvider = StateProvider<AllModsGrouping>((ref) => AllModsGrouping.none);

/// The All mods table's folded groups, as `<grouping>/<group id>`, for the session. A folded group's rows count as
/// not shown, so the bulk actions leave them alone.
final allModsCollapsedProvider = StateProvider<Set<String>>((ref) => const {});

/// The mods ticked in the All mods table, by folder id. The bulk actions take only the ones the table is showing.
final allModsSelectionProvider = StateProvider<Set<String>>((ref) => const {});

/// Whether a bulk action is running: one of the All mods selection bar's actions, or a loadout's Apply.
/// The mods' switches and the bar are greyed out while it is set.
/// Here rather than on a page, which is disposed on a switch of page while the action runs on.
final allModsBulkRunningProvider = StateProvider<bool>((ref) => false);

/// Watches whether a bulk action can't start now, as [runBulkAction] refuses one: another runs, or a switch press is in flight.
/// The buttons that start a bulk action, or that save what is on, are greyed out while it answers true.
bool watchBulkActionBlocked(WidgetRef ref) =>
    ref.watch(allModsBulkRunningProvider) || ref.watch(libraryTogglesProvider) > 0;

/// Runs [action] as a bulk action, with [allModsBulkRunningProvider] set until it ends, and answers true.
/// Answers false without running it while another bulk action runs or a switch press is in flight.
/// Under One at a time, a press and a bulk action running together could leave two of a character's mods on.
Future<bool> runBulkAction(ProviderContainer container, Future<void> Function() action) async {
  final running = container.read(allModsBulkRunningProvider.notifier);
  if (running.state || container.read(libraryTogglesProvider) > 0) return false;
  running.state = true;
  try {
    await action();
  } finally {
    running.state = false;
  }
  return true;
}

/// Returns once no bulk action is running, neither one of the All mods selection bar's actions nor a loadout's Apply.
/// An enable or a move in the middle of one could break a character's One at a time, which the bulk action is setting mod by mod on its own copy of the library.
/// The Library's switches are greyed out for the same reason.
Future<void> bulkActionEnded(ProviderContainer container) async {
  if (!container.read(allModsBulkRunningProvider)) return;
  final ended = Completer<void>();
  final subscription = container.listen<bool>(allModsBulkRunningProvider, (_, running) {
    if (!running && !ended.isCompleted) ended.complete();
  });
  try {
    await ended.future;
  } finally {
    subscription.close();
  }
}

/// Returns once the library's running read, if any, has ended, whether it read or failed. The caller reads
/// [libraryProvider] after it: a failed read keeps the list from before it as its value.
Future<void> libraryReadEnded(ProviderContainer container) async {
  if (!container.read(libraryProvider).isLoading) return;
  try {
    await container.read(libraryProvider.future);
  } catch (_) {
    // The caller asks the provider about the error.
  }
}

/// The mod switch presses not yet done, which run one at a time in the order pressed. While any are, the selection
/// bar is greyed out; the switches stay live, so the one pressed keeps keyboard focus.
final libraryTogglesProvider = NotifierProvider<LibraryToggles, int>(LibraryToggles.new);

/// Runs switch presses in turn: under One at a time, two running together could leave two of a character's mods on.
/// The state is how many are waiting or running.
///
/// A press on a mod whose folder is being written ([modWritesInProgressProvider]) waits for that write, outside the
/// queue, so presses on other mods go ahead.
class LibraryToggles extends Notifier<int> {
  /// The last turn's end, or null when none is waiting or running.
  Future<void>? _last;

  @override
  int build() => 0;

  /// Runs [toggle], a press on [modId], once no write holds that mod and every press before it is done.
  ///
  /// [toggle] answers false when it stopped without changing anything because a write began on [modId] while it
  /// waited for the user's answer; the press then waits for that write and runs again.
  Future<void> run(String modId, Future<bool> Function() toggle) {
    state++;
    return _whenFree(modId, toggle).whenComplete(() => state--);
  }

  Future<void> _whenFree(String modId, Future<bool> Function() toggle) async {
    while (true) {
      await _untilWritten(modId);
      // A write may have started while this press waited for its turn; it then waits for that one too.
      final ran = await _turn(() async {
        if (ref.read(modWritesInProgressProvider).contains(modId)) return false;
        return toggle();
      });
      if (ran) return;
    }
  }

  Future<void> _untilWritten(String modId) {
    if (!ref.read(modWritesInProgressProvider).contains(modId)) return Future.value();
    final free = Completer<void>();
    late final ProviderSubscription<Set<String>> watching;
    watching = ref.listen(modWritesInProgressProvider, (_, writing) {
      if (writing.contains(modId) || free.isCompleted) return;
      free.complete();
      watching.close();
    });
    return free.future;
  }

  Future<T> _turn<T>(Future<T> Function() body) {
    final previous = _last;
    final done = previous == null ? Future.sync(body) : previous.then((_) => body());
    final settled = _last = done.then((_) {}, onError: (_) {});
    settled.then((_) {
      if (identical(_last, settled)) _last = null;
    });
    return done;
  }
}

/// When the last check of the whole library finished this session, or null before one has.
final libraryCheckedAtProvider = StateProvider<DateTime?>((ref) => null);

/// The number on an Updates chip. A 0 is left out until the whole library was checked ([checkedAt]), since it would claim that it was.
int? updatesChipCount(int updates, {required DateTime? checkedAt}) => updates == 0 && checkedAt == null ? null : updates;

/// Which rows the character list shows.
enum CharacterListFilter { all, active, updates }

final characterListFilterProvider = StateProvider<CharacterListFilter>((ref) => CharacterListFilter.all);

/// Whether the character list hides the rows with no mods. Hydrated from `config.json` in `ApiService.initialize`,
/// written through `ApiService.setHideEmptyCharacters`.
final hideEmptyCharactersProvider = StateProvider<bool>((ref) => false);

/// Which of the character's mods the grid shows. One at a time, like the chips that set it.
///
/// [needsAttention] has no chip of its own unless something needs attention.
enum ModGridFilter { all, active, updates, favorites, needsAttention }

final modGridFilterProvider = StateProvider<ModGridFilter>((ref) => ModGridFilter.all);

/// The mod the details panel shows, by folder id. Null closes the panel.
final selectedModIdProvider = StateProvider<String?>((ref) => null);

/// The mod whose card is being dragged in the Library, or null. While it is set, the member tiles that would take it
/// are drawn as targets and a hint says where it can go.
final draggedModProvider = StateProvider<ModInfo?>((ref) => null);

/// The tabs of a mod's page in the Library.
enum ModPageTab { overview, keys, history, note }

/// The mod whose page the Library shows in place of the character view, and the tab it opened on.
///
/// State rather than a route, as the marketplace's open mod is: the Library is one of the shell's pages, and a page
/// left for another is disposed while this survives, so coming back shows the same mod.
@immutable
class ModPageRequest {
  const ModPageRequest(this.modId, {this.tab = ModPageTab.overview, String? pageKey}) : pageKey = pageKey ?? modId;

  final String modId;
  final ModPageTab tab;

  /// What the page is keyed by for as long as it is open, fixed when it opens: the folder's uid, or its id when it
  /// has none yet. A rename carries it over, and a uid the first snapshot assigns later doesn't change it, so neither
  /// sends the page back to its first tab or fetches again.
  final String pageKey;
}

/// The mod page shown over the Library's view (Characters, All mods or Updates). Null shows the view itself.
final openModPageProvider = StateProvider<ModPageRequest?>((ref) => null);

/// The user's note on each mod, by folder id. Hydrated in `ApiService.initialize`, written through
/// `ApiService.setModNote` (`docs/library-screen.md` §11).
final modNotesProvider = StateProvider<Map<String, String>>((ref) => const {});

/// The user's name for each of a mod's in-game keys, by folder id and then lower-case section name. Hydrated in
/// `ApiService.initialize`, written through `ApiService.setModKeyLabels` (`docs/key-editing.md` §2).
final modKeysProvider = StateProvider<Map<String, Map<String, String>>>((ref) => const {});

/// Whether turning one of a group's mods on turns the others off, for the groups the user has switched. Hydrated in
/// `ApiService.initialize`, written through `ApiService.setOneAtATime`. Read through [isOneAtATime].
final oneAtATimeProvider = StateProvider<Map<String, bool>>((ref) => const {});

/// The One at a time default for every character the user hasn't switched: Settings' "One active mod per character".
/// Hydrated in `ApiService.initialize`, written through `ApiService.setOneAtATimeDefault`.
final oneAtATimeDefaultProvider = StateProvider<bool>((ref) => true);

/// Whether [groupId] has a One at a time switch at all: unassigned mods belong to no one character, so there are no
/// "others" to turn off (`docs/library-screen.md` §10).
bool hasOneAtATime(String groupId) => groupId != unknownCharacterId;

/// The switch's state for [groupId]: the user's choice, or the default. The default is [agentsDefault] for a
/// character and off for a category.
bool isOneAtATime(Map<String, bool> choices, String groupId, {required bool agentsDefault}) {
  if (!hasOneAtATime(groupId)) return false;
  return choices[groupId] ?? (!isBuiltInCategory(groupId) && agentsDefault);
}

/// The mods turning [mod] on turns off: with its group's One at a time on, every other mod that is on and clashes
/// with it ([modsClash]). For an agent without members that is every other mod of the group.
/// Empty when [mod] is on already, since the press turns it off.
///
/// A clashing mod in [beingWritten] is included even when the library reads it off: its write turned it off and
/// would turn it back on when it ends, so it must be marked to stay off (`turnOffDuringWrite`).
Set<String> modsToSwitchOff(
  List<ModInfo> library,
  ModInfo mod,
  Map<String, bool> oneAtATime, {
  Set<String> beingWritten = const {},
  required bool agentsDefault,
}) {
  final group = libraryGroupOf(mod.characterId);
  if (mod.isActive || !isOneAtATime(oneAtATime, group, agentsDefault: agentsDefault)) return const {};
  return {
    for (final other in library)
      if ((other.isActive || beingWritten.contains(other.id)) && other.id != mod.id && modsClash(other, mod)) other.id,
  };
}

/// [modsToSwitchOff] for [mod] in [library], with One at a time, its default and the writes running read from
/// [container]: what a press, Turn on after installing or bulk Enable turns off.
/// Never an addon, and an addon turns nothing off: One at a time is for ordinary mods.
Set<String> switchOffFor(ProviderContainer container, List<ModInfo> library, ModInfo mod) =>
    _switchOff(container.read, library, mod);

/// [switchOffFor] with its inputs read through [read]: a container's `read`, or a provider's `ref.watch` so the
/// provider rebuilds when one changes.
Set<String> _switchOff(T Function<T>(ProviderListenable<T>) read, List<ModInfo> library, ModInfo mod) {
  final ordinary = ordinaryModsIn(library, knownAddons(read(addonsProvider)));
  if (!ordinary.any((m) => m.id == mod.id)) return const {};
  return modsToSwitchOff(
    ordinary,
    mod,
    read(oneAtATimeProvider),
    beingWritten: read(modWritesInProgressProvider),
    agentsDefault: read(oneAtATimeDefaultProvider),
  );
}

/// [library] after a switch that landed: the mods in [on] are on, those in [off] are off, and the others as they were.
List<ModInfo> withModsSwitched(List<ModInfo> library, {Set<String> on = const {}, Set<String> off = const {}}) => [
  for (final mod in library)
    if (on.contains(mod.id))
      mod.copyWith(isActive: true)
    else if (off.contains(mod.id))
      mod.copyWith(isActive: false)
    else
      mod,
];

/// The user's theme choice: light, dark, or whatever the desktop is set to.
///
/// Hydrated from `config.json`'s `theme` key in `ApiService.initialize` and
/// written through `ApiService.setThemeMode`, like the preferences below.
/// **Defaults to [ThemeMode.system]**, so until somebody says otherwise the app
/// is the colour the rest of their desktop already is.
final themeModeProvider = StateProvider<ThemeMode>((ref) => ThemeMode.system);

/// The accent colour: what marks a mod as on, the primary button, links.
///
/// Hydrated from `config.json`'s `accent` key in `ApiService.initialize` and written through `ApiService.setAccent`.
final accentProvider = StateProvider<Accent>((ref) => AccentChoice.violet);

/// The accent colour the user last picked, null when they never did. It stays while one of the app's own is on, so
/// they can go back to it.
final ownAccentProvider = StateProvider<OwnAccent?>((ref) => null);

/// What the desktop itself is set to, kept current by `MyApp`'s observer.
///
/// Only [ThemeMode.system] consults it. A provider rather than a direct
/// `PlatformDispatcher` read at each call site so a test can state the
/// desktop's answer, and so one observer serves the whole app.
final platformBrightnessProvider = StateProvider<Brightness>(
  (ref) => PlatformDispatcher.instance.platformBrightness,
);

/// Whether the app draws dark **right now** — the choice resolved against the
/// desktop.
///
/// The single answer to that question: every screen that paints its own colours
/// reads this, and `MaterialApp`'s `ThemeData` is built from it as well, so the
/// hand-rolled palettes and the Material one cannot disagree.
final isDarkModeProvider = Provider<bool>((ref) {
  return switch (ref.watch(themeModeProvider)) {
    ThemeMode.light => false,
    ThemeMode.dark => true,
    ThemeMode.system =>
      ref.watch(platformBrightnessProvider) == Brightness.dark,
  };
});

// Settings providers
final modsPathProvider = StateProvider<String>((ref) => '');

/// The configured ZZMI folder, the one holding `d3dx.ini`. Hydrated in `ApiService.initialize` and updated when
/// Settings saves the paths.
final zzmiPathProvider = StateProvider<String>((ref) => '');

/// ZZMI's folder of links, `Mods` under [zzmiPathProvider] in whatever case it is spelled on disk. Null with no ZZMI
/// folder set.
final linksFolderProvider = Provider<String?>((ref) {
  final zzmi = ref.watch(zzmiPathProvider);
  return zzmi.isEmpty ? null : linksFolderIn(zzmi);
});

/// Whether [zzmiPathProvider] names a ZZMI install: it holds `d3dx.ini`.
final zzmiFoundProvider = FutureProvider<bool>((ref) async {
  final path = ref.watch(zzmiPathProvider);
  if (path.isEmpty) return false;
  return File(p.join(path, 'd3dx.ini')).exists();
});

/// The file the sidebar's Launch game button starts when one is chosen; empty means the XXMI Launcher beside the
/// ZZMI folder ([xxmiLauncherProvider]). See `docs/launch-game.md`.
final launchTargetProvider = StateProvider<String>((ref) => '');

/// Whether a Launch game is waiting for the launcher to start, so a second one, from the sidebar or the command
/// palette, does nothing until it has.
final launchStartingProvider = StateProvider<bool>((ref) => false);

/// Whether the game is running, whoever started it, kept up to date by `GameWatchHost`.
final gameWatchProvider = NotifierProvider<GameWatch, GameState>(GameWatch.new);

/// What Launch game shows, and whether it can be pressed: only when [GameState.closed].
final gameStateProvider = Provider<GameState>(
  (ref) => ref.watch(launchStartingProvider) ? GameState.starting : ref.watch(gameWatchProvider),
);

/// The XXMI Launcher beside the configured ZZMI folder, or null when there is none there.
final xxmiLauncherProvider = FutureProvider<String?>((ref) async {
  final zzmi = ref.watch(zzmiPathProvider);
  if (zzmi.isEmpty) return null;
  final exe = xxmiLauncherBeside(zzmi);
  return await File(exe).exists() ? exe : null;
});

/// What Launch game passes the launcher, as typed.
final launchArgumentsProvider = StateProvider<String>((ref) => AppConstants.defaultLaunchArguments);

/// Linux only: the Wine or Proton that runs the launcher, empty for `wine` from PATH.
final wineRunnerProvider = StateProvider<String>((ref) => '');

/// Linux only: whether a Proton runner starts through umu-launcher rather than directly. On by default.
final wineUseUmuProvider = StateProvider<bool>((ref) => true);

/// The Wine and Proton builds on this machine, for Settings › Launching › Proton. Looked for again each time Settings
/// opens, so a build installed meanwhile shows up.
final wineRunnersProvider = FutureProvider.autoDispose<List<WineRunner>>(
  (ref) => PlatformServiceFactory.getInstance().findWineRunners(),
);

/// Linux only: the Wine prefix the launcher runs in, empty for the runner's own default.
final winePrefixProvider = StateProvider<String>((ref) => '');

/// How the folder in [winePrefixProvider] is laid out, for the warnings under it in Settings. Checked again each time
/// Settings opens, so a folder a runner has filled since loses its warning.
final winePrefixLayoutProvider = FutureProvider.autoDispose<WinePrefixLayout>(
  (ref) => winePrefixLayoutOf(ref.watch(winePrefixProvider)),
);

final autoRefreshProvider = StateProvider<bool>((ref) => false);

/// How the marketplace presents mods GameBanana flags as adult.
///
/// App-wide (hence here rather than in `marketplace_providers.dart`) and
/// hydrated from `config.json` in `ApiService.initialize`. Defaults to
/// [ContentFilterMode.blur], which honours GameBanana's own `_sInitialVisibility`
/// hint — the API filters nothing itself, so this is the only filter there is.
final contentFilterProvider =
    StateProvider<ContentFilterMode>((ref) => ContentFilterMode.blur);

/// The marketplace browse sort the user last chose.
///
/// Here rather than in `marketplace_providers.dart` for the same reason as the
/// content filter: it is a **persisted preference**, hydrated from `config.json` in
/// `ApiService.initialize`, not part of a browsing session. `MarketplaceQuery` reads
/// it for its starting sort, so the two are distinct on purpose — this is "what the
/// user prefers", the query's `sort` is "what is applied right now".
final marketplaceSortProvider =
    StateProvider<GbModSort>((ref) => kDefaultMarketplaceSort);

/// Whether Browse leaves out the mods already in the library, the **Hide installed** switch.
///
/// A persisted preference like the two above: hydrated from `config.json` in `ApiService.initialize`, written
/// through `ApiService.setMarketplaceHideInstalled`. Off by default.
final marketplaceHideInstalledProvider = StateProvider<bool>((ref) => false);

/// Whether a mod installed from Browse is turned on once it is in the library, the mod page's **Turn on after
/// installing** switch. It applies to a card's and the carousel's Install too.
///
/// A persisted preference like the one above, written through `ApiService.setMarketplaceTurnOnAfterInstall`. Off by
/// default.
final marketplaceTurnOnAfterInstallProvider = StateProvider<bool>((ref) => false);

/// Whether the mods an import creates are turned on once they are in the library, the review's **Turn on after import**
/// ([`docs/importing-mods.md`](../../docs/importing-mods.md) §6).
///
/// A persisted preference, written through `ApiService.setImportTurnOnAfter`. Off by default.
final importTurnOnAfterProvider = StateProvider<bool>((ref) => false);

/// Whether the whole-library update check runs on its own at startup.
///
/// Hydrated from `config.json` in `ApiService.initialize` and written through
/// `ApiService.setUpdateCheckOnLaunch`, like the two preferences above.
/// **Defaults to false**: mods are checked only when the user asks for it, and
/// this is the one way to ask in advance.
///
/// It governs *checking*. Applying an update is never automated — see
/// `docs/applying-updates.md` §7.
final updateCheckOnLaunchProvider = StateProvider<bool>((ref) => false);

/// Whether each run writes a log file.
///
/// **Defaults to true**, unlike the setting above, and for the opposite reason:
/// a log reaches nothing and costs kilobytes, and is worthless if it happened to
/// be switched off on the run that broke. This provider is only what the
/// *Settings switch* reads — the actual sink is decided in `main()` by reading
/// `config.json` directly, long before `SharedPreferences` exists.
final fileLoggingProvider = StateProvider<bool>((ref) => true);

/// The sort a fresh install starts on: newest submissions first.
///
/// Worth knowing what this trades away — `Generic_Newest` orders by
/// `_tsDateAdded`, so a mod published long ago and updated an hour ago sorts to its
/// *original* date and sinks far down the list. "Recently updated"
/// (`GbModSort.latestModified`) is the sort for that, and GameBanana's own site
/// surfaces updates too, so the two views differ. This only decides the *first*
/// run, since the choice is persisted from then on.
const GbModSort kDefaultMarketplaceSort = GbModSort.newest;

/// The browse sort a stored `marketplace_sort` name reads as: [kDefaultMarketplaceSort] for one this build doesn't
/// know, and for `latestComment`, which the Sort menu doesn't offer, so a stored one can't leave the menu with nothing
/// ticked.
GbModSort parseMarketplaceSort(Object? stored) => switch (GbModSort.byName(stored)) {
  null || GbModSort.latestComment => kDefaultMarketplaceSort,
  final sort => sort,
};

// Locale provider for localization
final localeProvider = StateProvider<Locale>((ref) => const Locale('en'));

/// Sort options for the mods list.
enum ModSort { added, nameAsc, nameDesc }

final modSortProvider = StateProvider<ModSort>((ref) => ModSort.added);

/// How many mods in the current view would survive the needs-attention filter.
///
/// Shown on its chip so pressing it is a decision rather than a guess, and the
/// chip hides at zero. Counted over the same list [visibleModsProvider] starts
/// from, so it can't claim mods the view doesn't contain.
final modsNeedingAttentionCountProvider = Provider<int>((ref) {
  return ref
      .watch(currentTabModsProvider)
      .where(modInfoNeedsAttention)
      .length;
});

/// The current view's mods after the grid's filter and sort.
final visibleModsProvider = Provider<List<ModInfo>>((ref) {
  final sort = ref.watch(modSortProvider);

  Iterable<ModInfo> result = ref.watch(currentTabModsProvider);

  switch (ref.watch(modGridFilterProvider)) {
    case ModGridFilter.all:
      break;
    case ModGridFilter.active:
      result = result.where((m) => m.isActive);
    case ModGridFilter.updates:
      // Ignored updates fall out here without a second rule: `hasUpdate` is
      // already false once a dismissal covers the finding.
      final checks = ref.watch(modUpdateChecksProvider);
      result = result.where((m) => checks[m.id]?.hasUpdate ?? false);
    case ModGridFilter.favorites:
      result = result.where((m) => m.isFavorite);
    case ModGridFilter.needsAttention:
      result = result.where(modInfoNeedsAttention);
  }

  var list = result.toList();
  switch (sort) {
    case ModSort.added:
      list = sortedByInstallDate(list);
      break;
    case ModSort.nameAsc:
      list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      break;
    case ModSort.nameDesc:
      list.sort((a, b) => b.name.toLowerCase().compareTo(a.name.toLowerCase()));
      break;
  }
  return list;
});

/// Whether an update check the user started, of the whole library or of the ticked mods, is running. Read by every
/// control that would start another, since two passes would race their results into one map. Set by
/// `LibraryActionsHost`.
final libraryCheckRunningProvider = StateProvider<bool>((ref) => false);

/// The mods the running check has reached so far, by folder id: their pages are in hand and their verdicts are on
/// the way. Empty while no check runs. The Updates page's coverage strip fills from it.
final libraryCheckProgressProvider = StateProvider<Set<String>>((ref) => const {});

// ── Update checks ───────────────────────────────────────────────────────────

/// What the last update check concluded, per mod folder id.
///
/// **Session-scoped, and deliberately not persisted.** Mods are checked only
/// when the user asks for it, so a verdict restored
/// from disk would be an assertion about a mod page nobody has looked at since,
/// on a screen whose whole job is to say what is true now. Emptying on restart
/// costs one press and cannot be stale.
///
/// Keyed by folder id, which is also the rename key: renaming a mod orphans its
/// verdict until the next check. That is the correct way round — the alternative
/// is a verdict following a folder whose identity the rename may have been part
/// of changing.
final modUpdateChecksProvider =
    StateProvider<Map<String, UpdateCheck>>((ref) => const {});

/// Drops [modId]'s verdict after a write that changed which downloads its folder holds, such as a patch put in or
/// taken out. The verdict names layers, so the folder reads as not checked until the next check rather than naming
/// one that is gone.
void forgetUpdateCheck(ProviderContainer container, String modId) {
  final checks = container.read(modUpdateChecksProvider.notifier);
  if (!checks.state.containsKey(modId)) return;
  checks.state = {...checks.state}..remove(modId);
}

/// What a check is starting from, taken as it starts, for [changedDuringCheck] at its end.
UpdateCheckStart updateCheckStart(ProviderContainer container) => UpdateCheckStart(
      checks: container.read(modUpdateChecksProvider),
      mods: container.read(modsProvider),
      writesStarted: container.read(modWritesStartedProvider),
      writing: container.read(modWritesInProgressProvider),
    );

/// The folders whose tracking changed since [start], whose verdicts the check leaves as they are
/// (`UpdateCheckStart.changedSince`).
Set<String> changedDuringCheck(ProviderContainer container, UpdateCheckStart start) => start.changedSince(
      checks: container.read(modUpdateChecksProvider),
      mods: container.read(modsProvider),
      writing: container.read(modWritesInProgressProvider),
      writesStarted: container.read(modWritesStartedProvider),
    );

/// The mod pages the whole-library checks fetched, by remote mod id. A check of ticked mods only refreshes the ones
/// here; the rest of what it fetches goes to [fetchedModPagesProvider].
///
/// Session-scoped for exactly the reasons [modUpdateChecksProvider] is, and
/// kept for one reason: **the resolution screen has to be re-openable.** Built
/// only from the outcome of a press, it could be shown once and never again.
/// Holding the records makes reopening free, and a screen opened with none
/// simply runs the check it would have run anyway.
///
/// Never persisted, so a record can only ever be as old as the current session
/// — a resolution question asked against a mod page nobody has looked at since
/// last week is the same mistake as a restored verdict.
final modUpdateRecordsProvider =
    StateProvider<Map<int, GbMod>>((ref) => const {});

/// Mod pages fetched this session **outside a whole-library check**: by an install, by a check of ticked mods, and
/// by the dialogs that look a mod up.
///
/// Kept apart from [modUpdateRecordsProvider] because a record there also means "the check reached this mod", which
/// the resolution screen counts on: a page an install fetched would have it report every other mod as unreached.
final fetchedModPagesProvider = StateProvider<Map<int, GbMod>>((ref) => const {});

/// Every mod page in hand this session, for the surfaces that only display one: the card's file line and the
/// details panel. A mod installed a moment ago names its file, author and upload date without a check.
final knownModPagesProvider = Provider<Map<int, GbMod>>((ref) {
  return {...ref.watch(fetchedModPagesProvider), ...ref.watch(modUpdateRecordsProvider)};
});

/// Keeps [pages] in [fetchedModPagesProvider] for this session.
///
/// A page the whole-library check already holds is refreshed there too: the check's records win over fetched pages
/// on display, so a newer page fetched since would otherwise show the older one's file and date. No record is added
/// for a page the check didn't hold, since a record means the check reached that mod.
/// In both maps a held page is kept over an older one: the whole check bypasses the response cache and a mod's page
/// does not, so a page fetched later can still be the older read.
void keepModPages(WidgetRef ref, Map<int, GbMod> pages) {
  if (pages.isEmpty) return;
  bool notOlder(Map<int, GbMod> held, MapEntry<int, GbMod> page) {
    final kept = held[page.key];
    return kept == null || !_olderModPage(page.value, kept);
  }
  final fetched = ref.read(fetchedModPagesProvider.notifier);
  fetched.state = {
    ...fetched.state,
    for (final e in pages.entries)
      if (notOlder(fetched.state, e)) e.key: e.value,
  };
  final records = ref.read(modUpdateRecordsProvider.notifier);
  final held = {
    for (final e in pages.entries)
      if (records.state.containsKey(e.key) && notOlder(records.state, e)) e.key: e.value,
  };
  if (held.isNotEmpty) records.state = {...records.state, ...held};
}

/// Whether [page] is an older read of a mod page than [than]: its newest file or its last update is earlier. A date
/// either one lacks decides nothing.
bool _olderModPage(GbMod page, GbMod than) {
  bool earlier(DateTime? a, DateTime? b) => a != null && b != null && a.isBefore(b);
  return earlier(_newestFileDate(page), _newestFileDate(than)) || earlier(page.dateUpdated, than.dateUpdated);
}

DateTime? _newestFileDate(GbMod page) {
  DateTime? newest;
  for (final file in page.files ?? const []) {
    final added = file.dateAdded;
    if (added != null && (newest == null || added.isAfter(newest))) newest = added;
  }
  return newest;
}

/// Takes back the ignored update on the layer of [mod] that [subject] names, and rescans. Returns false when the
/// sidecar could not be written.
///
/// The session's verdict is re-folded too (`refoldDismissal`, as the update dialog's undo does): the badge reads it,
/// and a rescan alone leaves it saying "ignored" until the next check. A single verdict about another page is left
/// alone. [writer] is the caller's seam, the library service's write by default.
Future<bool> stopIgnoringUpdate(
  ProviderContainer container, {
  required ModInfo mod,
  required DownloadKey subject,
  OriginWriter? writer,
}) async {
  final write = writer ?? originWriterFor(container.read(modManagerServiceProvider.future));
  final result = await whileWritingMod(
    container,
    mod.id,
    () => write(mod.id, (origin) => origin?.withDismissal(subject: subject, until: null)),
  );
  if (!result.ok) return false;
  final checks = container.read(modUpdateChecksProvider.notifier);
  if (checks.state[mod.id] case final check? when check.layers.length > 1 || check.subject == subject) {
    checks.state = {...checks.state, mod.id: refoldDismissal(check, subject, false)};
  }
  await container.read(libraryProvider.notifier).rescan();
  return true;
}

/// Ignores the update [check] found on [mod], as the update dialog's Ignore does, and rescans. Returns the layers it
/// dismissed, which [stopIgnoringUpdate] takes back one by one; empty when the sidecar could not be written, or the
/// check names nothing to ignore.
///
/// The dismissal is written on the layer whose page has the update, up to the newest file the check reported
/// (`UpdateCheck.dismissableUpTo`), so anything uploaded after speaks up again.
///
/// **This is the folder's Ignore**, so it also dismisses every other layer of the same page whose finding lists the
/// same files: a newer file nobody labelled is listed under both a base and a patch from one page, and dismissed on
/// the winner alone, the other layer wins the re-fold with the file just ignored. The update dialog's and History's
/// Ignore act on one layer and stay per layer.
Future<Set<DownloadKey>> ignoreUpdate(
  ProviderContainer container, {
  required ModInfo mod,
  required UpdateCheck check,
  OriginWriter? writer,
}) async {
  final subject = check.subject;
  final until = check.dismissableUpTo;
  if (subject == null || until == null) return const <DownloadKey>{};
  Set<int> listed(UpdateCheck verdict) => {for (final file in verdict.newerFiles) file.idRow};
  final same = listed(check);
  final dismissals = <DownloadKey, DateTime>{
    subject: until,
    for (final layer in check.layers)
      if (layer.key case final key? when key != subject && key.modId == subject.modId)
        if (layer.check.hasUpdate && same.isNotEmpty && setEquals(listed(layer.check), same))
          key: ?layer.check.dismissableUpTo,
  };
  final write = writer ?? originWriterFor(container.read(modManagerServiceProvider.future));
  final result = await whileWritingMod(
    container,
    mod.id,
    () => write(mod.id, (origin) {
      var next = origin;
      for (final entry in dismissals.entries) {
        next = next?.withDismissal(subject: entry.key, until: entry.value);
      }
      return next;
    }),
  );
  if (!result.ok) return const <DownloadKey>{};
  final checks = container.read(modUpdateChecksProvider.notifier);
  if (checks.state[mod.id] case final held?) {
    var refolded = held;
    for (final key in dismissals.keys) {
      refolded = refoldDismissal(refolded, key, true);
    }
    checks.state = {...checks.state, mod.id: refolded};
  }
  await container.read(libraryProvider.notifier).rescan();
  return dismissals.keys.toSet();
}

/// Writes the titles of [pages] onto the sidecars of the library's mods whose downloads they name
/// (`ModDownload.name`), and rescans when one changed. Run after a check, which fetches every tracked mod's page.
///
/// A failure is logged and goes no further: the name is a display copy, and the next check tries again. [writer] is
/// the caller's seam, the library service's write by default.
Future<void> rememberDownloadNamesFrom(WidgetRef ref, Map<int, GbMod> pages, {OriginWriter? writer}) async {
  if (pages.isEmpty) return;
  // A mod whose folder is being written is left out, with nothing said: the next page fetched names it.
  final writing = ref.read(modWritesInProgressProvider);
  final mods = ref.read(modsProvider).where((m) => !writing.contains(m.id));
  final library = ref.read(libraryProvider.notifier);
  final write = writer ?? originWriterFor(ref.read(modManagerServiceProvider.future));
  try {
    final wrote = await rememberDownloadNames(mods: mods, pages: pages, write: write);
    if (wrote) await library.rescan();
  } catch (e) {
    _log.warning('download names were not saved', error: e);
  }
}

/// What the resolution screen would show for the records currently in hand.
///
/// Derived rather than stored, so it tracks the library as a rescan changes it:
/// resolving a mod through the per-mod dialog removes its row here without the
/// records being re-fetched.
///
/// Planned with no records in hand as well, because the untracked list needs no mod page.
/// Its `unreachable` then counts every tracked mod, which is "not looked up yet" rather than a failure.
final bulkResolutionPlanProvider = Provider<BulkResolutionPlan>((ref) {
  return planBulkResolution(
    mods: ref.watch(ordinaryModsProvider),
    records: ref.watch(modUpdateRecordsProvider),
  );
});

/// What a "check all" would look up.
///
/// Built from the **whole library** ([ordinaryModsProvider]) rather than from what the
/// All mods table shows, and that is a deliberate departure from where "mark as
/// current" gets its list. The rule those two follow is the same one: *a bulk
/// control must act on the set the user can see*. What differs is the stake.
/// "Assume current" **rewrites sidecars**, so acting past the rows on screen is
/// a silent change to mods the user never enumerated. A check writes nothing at all; its only effect is badges, and those are drawn
/// across the whole library — so scoping it to one character tab would leave
/// every other tab looking checked-and-clean when it was never asked about.
final bulkUpdateCheckPlanProvider = Provider<BulkUpdateCheckPlan>((ref) {
  return planBulkUpdateCheck(ref.watch(ordinaryModsProvider));
});

/// How many mods **in the current view** the last check flagged.
///
/// Scoped exactly like [modsNeedingAttentionCountProvider], and for the same
/// reason: it is the number on a control that *filters*, so it has to describe
/// what pressing it would leave on screen. A library-wide number on a character
/// tab would promise mods the filter cannot reach.
///
/// Note the asymmetry with [bulkUpdateCheckPlanProvider], which is deliberate:
/// the **check** covers the whole library because its badges are drawn on every
/// tab, while the **filter** covers this tab because that is all it can narrow.
///
/// Counted over the mods rather than over the results map so a mod deleted since
/// the check can't keep contributing to the number, and ignored updates fall out
/// for free because [UpdateCheck.hasUpdate] is already false for them.
final modsWithUpdatesCountProvider = Provider<int>((ref) {
  final checks = ref.watch(modUpdateChecksProvider);
  if (checks.isEmpty) return 0;
  return ref
      .watch(currentTabModsProvider)
      .where((mod) => checks[mod.id]?.hasUpdate ?? false)
      .length;
});

/// How many mods **anywhere in the library** have an update to show.
///
/// Deliberately library-wide where [modsWithUpdatesCountProvider] is
/// view-scoped, and the two are not interchangeable. A control that *filters*
/// wants the view count, because that is what pressing it would leave on
/// screen; anything **reporting what a check found** wants this one, or the
/// same sentence means "in your library" or "on this character tab" depending
/// on where the user happened to be standing.
final libraryUpdateCountProvider = Provider<int>((ref) {
  final checks = ref.watch(modUpdateChecksProvider);
  if (checks.isEmpty) return 0;
  return ref
      .watch(ordinaryModsProvider)
      .where((mod) => checks[mod.id]?.hasUpdate ?? false)
      .length;
});

/// Whether any of them do. Drives the Updates filters switching *themselves* off
/// once there is nothing left to show — on the view-scoped count that would fire
/// merely because the user picked a character with no updates of its own,
/// giving a filter that vanishes when you look somewhere else.
final libraryHasUpdatesProvider = Provider<bool>((ref) {
  return ref.watch(libraryUpdateCountProvider) > 0;
});

/// The mods **anywhere in the library** with a newer file that can be installed, each with its verdict: what the
/// "Update N" button counts and the bulk update dialog lists, less the ones already in an update run
/// ([modsToUpdateProvider]).
///
/// Not [libraryUpdateCountProvider]: that is the sidebar's number and counts every verdict that shows an update,
/// including those with no file to name. A button that promised N cards and opened with fewer would be wrong, so this
/// counts only the mods the dialog can offer (`installableUpdatesOf`). Library-wide for the reason that provider is.
final updatableModsProvider = Provider<List<(ModInfo, UpdateCheck)>>((ref) {
  final checks = ref.watch(modUpdateChecksProvider);
  if (checks.isEmpty) return const [];
  return installableUpdatesOf(ref.watch(ordinaryModsProvider), checks);
});

/// The mods Update N offers: those with a newer file to install ([updatableModsProvider]) whose layer is not already in an update job that has not ended ([layersInRun]), one Cancel all reached included until its stage settles.
/// A press during a run adds only these (`docs/update-runs.md` §9).
final modsToUpdateProvider = Provider<List<(ModInfo, UpdateCheck)>>((ref) {
  final updatable = ref.watch(updatableModsProvider);
  if (updatable.isEmpty) return const [];
  // Selected, so a progress tick does not recompute the list.
  final inRun = ref.watch(downloadQueueProvider.select(layersInRun));
  if (inRun.isEmpty) return updatable;
  return [
    for (final entry in updatable)
      if (entry.$2.subject case final layer? when !inRun.contains(entry.$1.id, layer)) entry,
  ];
});

/// How many mods [modsToUpdateProvider] holds: the N of "Update N".
final modsToUpdateCountProvider = Provider<int>((ref) => ref.watch(modsToUpdateProvider).length);

/// Whether the list of mods to update is open, so a second press of Update N, on this page or another, opens no second
/// one. Set by `showUpdateModal`.
final updateModalOpenProvider = StateProvider<bool>((ref) => false);

/// Pre-update snapshots, in `<appData>/backups`.
///
/// One instance so the retention policy is stated once. Nothing here reads
/// config, so it needs no async initialisation — the path comes from
/// [PathHelper], the same way the downloads folder does.
final snapshotServiceProvider = Provider<SnapshotService>(
  (ref) => SnapshotService(policy: RetentionPolicy(keepPerMod: ref.watch(snapshotsToKeepProvider))),
);

/// How many saved versions each mod keeps: Settings' "Snapshots to keep". Hydrated in `ApiService.initialize`,
/// written through `ApiService.setSnapshotsToKeep`. A lower number clears the extra ones the next time a saved
/// version is taken.
final snapshotsToKeepProvider = StateProvider<int>((ref) => defaultSnapshotsToKeep);

/// Whether a mod turned on or off while the game runs says to press F10: Settings' "Remind me to press F10".
final remindF10Provider = StateProvider<bool>((ref) => true);

/// Asks whether the game is running, as `PlatformService.isGameRunning`. A provider so a test can answer for it.
final isGameRunningProvider = Provider<Future<bool> Function()>(
  (ref) => () => PlatformServiceFactory.getInstance().isGameRunning(),
);

/// Asks whether the XXMI Launcher is open, as `PlatformService.isLauncherRunning`, which throws when it can't look.
/// A provider so a test can answer for it.
final isLauncherRunningProvider = Provider<Future<bool> Function()>(
  (ref) => () => PlatformServiceFactory.getInstance().isLauncherRunning(),
);

/// Which mods have a snapshot to roll back to, **by uid**.
///
/// A single directory listing of `<appData>/backups` — the folder names *are*
/// the answer, so this reads no manifests and walks no files. It exists so the
/// context menu can offer "restore a previous version" only where there is one,
/// rather than showing a permanently-present entry that usually opens an empty
/// dialog.
///
/// Uids rather than mod names, because that is what the store is keyed by; the
/// caller compares against `ModInfo.uid`, which the scan already carries. A mod
/// with no uid is absent from this by construction, which is correct — every
/// mod is given one at install or on the scan, so the only folder without one
/// is one that cannot be written, and nothing could have been filed under an
/// identity that never reached disk.
///
/// Invalidated by whatever writes a snapshot; there is no watcher, because the
/// only things that create one are inside this app.
final modBackupsProvider = FutureProvider<Set<String>>((ref) async {
  return ref.read(snapshotServiceProvider).uidsWithSnapshots();
});

/// The mods, by folder id, whose folders an update, a reinstall, a patch installed or taken out, a restore or a reorder of its patches is changing right now,
/// or whose sidecar a write is changing: an Ignore, a marking or its Undo, the tracking screen, a character change by dropping its card on a row.
/// The History tab of the mod's page holds its buttons while its mod is here: nothing else on screen shows the write is running,
/// and a second write into the same folder would snapshot it half done. A switch press on the mod waits for it ([LibraryToggles]).
final modWritesInProgressProvider = StateProvider<Set<String>>((ref) => const {});

/// What a write that changes a mod's files is, so a screen waiting on it can say what is running.
enum ModWriteKind { update, reinstall, patchInstall, takeOut, restore, reorder }

/// The kinds of the named writes running on each mod in [modWritesInProgressProvider], oldest first. A write that
/// names no kind is in the set alone.
final modWriteKindsProvider = StateProvider<Map<String, List<ModWriteKind>>>((ref) => const {});

/// How many writes are running on each mod in [modWritesInProgressProvider], so a mod stays there until its last one
/// ends.
final _modWriteCountsProvider = StateProvider<Map<String, int>>((ref) => const {});

/// How many writes have started on each mod this session, by folder id. An update check compares it from start to
/// end (`UpdateCheckStart`), which catches a write that ended before the results landed but whose rescan hadn't.
final modWritesStartedProvider = StateProvider<Map<String, int>>((ref) => const {});

/// Runs [write] with [modId] in [modWritesInProgressProvider], counted in [modWritesStartedProvider] and in [WritesInFlight.shared], which closing the app waits for.
/// [kind] names it in [modWriteKindsProvider] while it runs.
/// The first of a mod's running writes records whether the mod was on as it started, for [onAfterWrite].
///
/// [WritesInFlight.track] is outermost, so a write that closing holds back marks nothing and leaves no mod waiting on it.
Future<T> whileWritingMod<T>(ProviderContainer container, String modId, Future<T> Function() write, {ModWriteKind? kind}) =>
    WritesInFlight.shared.track(() async {
      final counts = container.read(_modWriteCountsProvider.notifier);
      final busy = container.read(modWritesInProgressProvider.notifier);
      final kinds = container.read(modWriteKindsProvider.notifier);
      void add(int delta) {
        final count = (counts.state[modId] ?? 0) + delta;
        counts.state = {...counts.state, modId: count}..removeWhere((_, n) => n <= 0);
        busy.state = counts.state.keys.toSet();
      }

      void name(bool running) {
        if (kind == null) return;
        final named = [...?kinds.state[modId]];
        running ? named.add(kind) : named.remove(kind);
        kinds.state = {...kinds.state, modId: named}..removeWhere((_, list) => list.isEmpty);
      }

      final started = container.read(modWritesStartedProvider.notifier);
      started.state = {...started.state, modId: (started.state[modId] ?? 0) + 1};
      final onAtStart = container.read(_onAtWriteStartProvider.notifier);
      if (!busy.state.contains(modId)) {
        // Read off [libraryProvider], not [modsProvider]: a read of [modsProvider] leaves it listening, so every later invalidate of the library would scan.
        // A library nobody has read yet holds no mod, and reading it would start a scan.
        // A library that has been invalidated is rebuilt by this read rather than at the next frame, and while that scan runs the read answers with the previous list.
        final mods = container.read(libraryProvider.exists) ? container.read(libraryProvider).value : null;
        final active = mods?.where((m) => m.id == modId).firstOrNull?.isActive ?? false;
        onAtStart.state = {...onAtStart.state, modId: active};
      }
      name(true);
      add(1);
      try {
        return await write();
      } finally {
        name(false);
        add(-1);
        if (!busy.state.contains(modId)) {
          final marked = container.read(_turnedOffDuringWriteProvider.notifier);
          if (marked.state.contains(modId)) marked.state = {...marked.state}..remove(modId);
          if (onAtStart.state.containsKey(modId)) onAtStart.state = {...onAtStart.state}..remove(modId);
        }
      }
    });

/// Whether a write of [modId] runs now, or has started since [modWritesStartedProvider] held [startedBefore] for it.
/// For a press that asked the user something: a write running would race its link, and one that ended may have changed what was asked about.
bool writeBeganSince(ProviderContainer container, String modId, int? startedBefore) =>
    container.read(modWritesStartedProvider)[modId] != startedBefore ||
    container.read(modWritesInProgressProvider).contains(modId);

/// How many writes [whileWritingMod] is running on [modId] now.
int modWritesRunning(ProviderContainer container, String modId) => container.read(_modWriteCountsProvider)[modId] ?? 0;

/// [whileWritingMod], with [modId]'s write counter ([modWritesStartedProvider]) as this write started, its own count included,
/// or null when another write was running on the folder then: what an update run's Undo compares the counter against later.
Future<(T, int?)> whileWritingModCounted<T>(
  ProviderContainer container,
  String modId,
  Future<T> Function() write, {
  ModWriteKind? kind,
}) =>
    whileWritingMod(container, modId, kind: kind, () async {
      final started = modWritesRunning(container, modId) == 1 ? container.read(modWritesStartedProvider)[modId] : null;
      return (await write(), started);
    });

/// Files [modId] under the character or category [characterId] (empty for none) in its sidecar, mirrored to `config.json`,
/// as dropping its card on a row of the character list does, and under [member] when its agent lists it (the whole agent
/// without). Marked as a write of the folder, since the sidecar is in it.
Future<bool> retagMod(ProviderContainer container, String modId, String characterId, {String? member}) =>
    whileWritingMod(
      container,
      modId,
      () async =>
          (await container.read(modManagerServiceProvider.future)).setModCharacter(modId, characterId, member: member),
    );

/// Settings' Automatic tagging: tags every untagged mod whose folder name names a character, each folder's write marked as [retagMod] marks it.
/// Answers `folder name → (character id, member)` for each one it tagged.
Future<Map<String, ({String characterId, String? member})>> autoTagLibrary(ProviderContainer container) async =>
    (await container.read(modManagerServiceProvider.future)).autoTagAllMods(
      tag: (modId, characterId, member) => retagMod(container, modId, characterId, member: member),
    );

/// The mods One at a time turned off while their folders were being written. The write leaves such a mod off when it
/// ends rather than turning it back on, which would also place its shader files again (`docs/applying-updates.md`).
final _turnedOffDuringWriteProvider = StateProvider<Set<String>>((ref) => const {});

/// Asked as One at a time turns off [modId] to turn another of its character's mods on. When its folder is being
/// written, marks it so the write leaves it off, and answers true.
bool turnOffDuringWrite(ProviderContainer container, String modId) {
  if (!container.read(modWritesInProgressProvider).contains(modId)) return false;
  final marked = container.read(_turnedOffDuringWriteProvider.notifier);
  marked.state = {...marked.state, modId};
  return true;
}

/// Whether the running write of [modId] must not turn it on: it was turned off during the write, or it was off as the
/// write started (left off by one that broke) and turning it on would turn off another mod under One at a time. The
/// user picked that one since.
bool leftOffAfterWrite(ProviderContainer container, String modId) {
  if (container.read(_turnedOffDuringWriteProvider).contains(modId)) return true;
  if (container.read(_onAtWriteStartProvider)[modId] ?? true) return false;
  final library = container.read(libraryProvider.exists) ? container.read(libraryProvider).value : null;
  if (library == null) return false;
  // An addon isn't among them: it turns no other mod off, so no pick of the user's keeps it off.
  final ordinary = ordinaryModsIn(library, knownAddons(container.read(addonsProvider)));
  final mod = ordinary.where((m) => m.id == modId).firstOrNull;
  if (mod == null) return false;
  return modsToSwitchOff(ordinary, mod, container.read(oneAtATimeProvider),
          agentsDefault: container.read(oneAtATimeDefaultProvider))
      .isNotEmpty;
}

/// Whether each mod in [modWritesInProgressProvider] was on as its first running write started, by folder id.
/// A mod the library doesn't hold yet reads off.
final _onAtWriteStartProvider = StateProvider<Map<String, bool>>((ref) => const {});

/// Whether [mod] will be on when its running writes end: on as the first of them started, and not turned off during them.
/// A mod not being written reads as its switch, [ModInfo.isActive].
bool onAfterWrite(ProviderContainer container, ModInfo mod) {
  final onAtStart = container.read(_onAtWriteStartProvider)[mod.id];
  if (onAtStart == null || !container.read(modWritesInProgressProvider).contains(mod.id)) return mod.isActive;
  return onAtStart && !leftOffAfterWrite(container, mod.id);
}

/// What a change to the stored loadouts came to.
enum LoadoutWriteResult {
  saved,

  /// `loadouts.json` can't be read, so nothing is written over it.
  unreadable,

  /// The name is empty once trimmed.
  nameEmpty,

  /// Another stored loadout has the name, ignoring case.
  nameTaken,

  /// The Undo asked for is no longer the loadout's kept one: it was used, forgotten, or replaced by a later change.
  nothingToUndo,

  /// The loadout is not stored (Vanilla never is), or the file could not be written.
  failed,
}

/// The one store of `loadouts.json` for the app's lifetime, so its refusal to write over an unreadable file holds.
/// Tests override it with one at a temporary path.
final loadoutStoreProvider = Provider<LoadoutStore>((ref) => LoadoutStore());

/// The stored loadouts, changed only through [LoadoutsNotifier].
/// Vanilla is never among them: screens append `Loadout.vanilla` last, with its translated name.
final loadoutsProvider = AsyncNotifierProvider<LoadoutsNotifier, LoadoutsRead>(LoadoutsNotifier.new);

/// The stored loadouts in [read], a value of [loadoutsProvider], or null until the file is read and while it can't be.
List<Loadout>? storedLoadouts(AsyncValue<LoadoutsRead> read) => switch (read.value) {
      LoadoutsReadOk(:final loadouts) => loadouts,
      _ => null,
    };

/// The stored loadout [id] as [read] holds it now, or null while it isn't stored or the file isn't read.
/// A caller holding an older copy falls back to that, so a rename since shows when the loadout is still there.
Loadout? storedLoadout(AsyncValue<LoadoutsRead> read, String id) => storedLoadouts(read)?.where((l) => l.id == id).firstOrNull;

/// The loadout the Loadouts page shows, by id; null or an id no longer listed shows the first.
/// Here rather than on the page, which is disposed on a switch of page.
final selectedLoadoutProvider = StateProvider<String?>((ref) => null);

/// Each loadout's Undo card while it is on screen, by loadout id, kept by `holdUndoCard`.
/// A newer change that keeps a set for the loadout dismisses the card held here, whose Undo no longer names the kept set.
final loadoutUndoCardsProvider = Provider<Map<String, NotificationHandle>>((ref) => {});

sealed class _LoadoutsChange {
  const _LoadoutsChange();
}

class _WriteLoadouts extends _LoadoutsChange {
  const _WriteLoadouts(this.loadouts);
  final List<Loadout> loadouts;
}

/// Nothing is written, and the change answers [result].
class _WriteNothing extends _LoadoutsChange {
  const _WriteNothing(this.result);
  final LoadoutWriteResult result;
}

/// The set and save time a save (`kind` `save`) or a character taken out (`take_out`) replaced, under the token of that change.
typedef _KeptSet = ({int token, String kind, List<LoadoutEntry> entries, DateTime savedAt});

/// Every change to the stored loadouts: the Loadouts page, the save window and Add to loadout all write through it.
///
/// Changes run one at a time, each on the list the one before it left, and each writes the whole list.
/// A change returns [LoadoutWriteResult.unreadable] and writes nothing while the file can't be read.
/// The set a save or a character taken out replaces is kept in memory for its Undo (`docs/loadouts.md` §4, §6).
/// Each kept set has a token, so a notification acts on its own change's Undo and never on a later one's.
class LoadoutsNotifier extends AsyncNotifier<LoadoutsRead> {
  final SerialQueue _queue = SerialQueue();

  /// Each loadout's set from before its last save or character taken out, by loadout id.
  /// It goes with its [forgetUndo] or [undo], with the next change to the loadout's set, and with the loadout.
  final Map<String, _KeptSet> _kept = {};
  int _lastToken = 0;

  /// Reads before any change can write, so the store knows whether the file could be read.
  @override
  Future<LoadoutsRead> build() => ref.watch(loadoutStoreProvider).read();

  /// The set the change [token] names replaced in loadout [id], while it is still the one [undo] writes back.
  List<LoadoutEntry>? undoFor(String id, int token) => _current(id, token)?.entries;

  /// Drops loadout [id]'s kept set, unless a later change has already replaced the one [token] names.
  /// It waits its turn in the queue, so an [undo] called before it still finds the set.
  Future<void> forgetUndo(String id, int token) => _queue.run(() async {
        if (_current(id, token) != null) _kept.remove(id);
      });

  _KeptSet? _current(String id, int token) => _kept[id]?.token == token ? _kept[id] : null;

  /// Stores a new loadout last in the list, and answers its id when it is saved.
  Future<({LoadoutWriteResult result, String? id})> create(String name, List<LoadoutEntry> entries) async {
    final id = Loadout.newId();
    final trimmed = name.trim();
    final stored = List<LoadoutEntry>.unmodifiable(entries);
    final result = await _change(
      (loadouts) => switch (_nameRefusal(loadouts, trimmed)) {
        final refused? => _WriteNothing(refused),
        null => _WriteLoadouts([
            ...loadouts,
            Loadout(id: id, name: trimmed, entries: stored, savedAt: DateTime.now().toUtc()),
          ]),
      },
      () => _loadoutsLog.info('loadout saved', fields: {'loadout': id, 'name': trimmed, 'mods': stored.length}),
    );
    return (result: result, id: result == LoadoutWriteResult.saved ? id : null);
  }

  /// Replaces loadout [id]'s set with [entries], keeping the set it had for [undo] under the token it answers.
  /// Answers [LoadoutWriteResult.saved] and no token, without writing, when [entries] are the set it has, in any order.
  Future<({LoadoutWriteResult result, int? undoToken})> saveInto(String id, List<LoadoutEntry> entries) {
    final stored = List<LoadoutEntry>.unmodifiable(entries);
    return _keepingUndo(
      id,
      'save',
      (loadout) => _sameEntries(loadout.entries, stored) ? null : loadout.copyWith(entries: stored, savedAt: DateTime.now().toUtc()),
      () => _loadoutsLog.info('loadout saved', fields: {'loadout': id, 'mods': stored.length}),
    );
  }

  /// Renames loadout [id]; its set and the Undo kept for it stay as they are.
  Future<LoadoutWriteResult> rename(String id, String name) {
    final trimmed = name.trim();
    return _changeOne(
      id,
      (loadout) => loadout.copyWith(name: trimmed),
      () => _loadoutsLog.info('loadout renamed', fields: {'loadout': id, 'name': trimmed}),
      refuse: (loadouts) => _nameRefusal(loadouts, trimmed, except: id),
    );
  }

  /// Stores a copy of loadout [id]'s set under [name], last in the list, and answers the copy's id when it is saved.
  Future<({LoadoutWriteResult result, String? id})> duplicate(String id, String name) async {
    final copyId = Loadout.newId();
    final trimmed = name.trim();
    final result = await _change(
      (loadouts) {
        if (_nameRefusal(loadouts, trimmed) case final refused?) return _WriteNothing(refused);
        final source = loadouts.where((l) => l.id == id).firstOrNull;
        if (source == null) return const _WriteNothing(LoadoutWriteResult.failed);
        return _WriteLoadouts([
          ...loadouts,
          Loadout(id: copyId, name: trimmed, entries: source.entries, savedAt: source.savedAt),
        ]);
      },
      () => _loadoutsLog.info('loadout duplicated', fields: {'loadout': copyId, 'from': id, 'name': trimmed}),
    );
    return (result: result, id: result == LoadoutWriteResult.saved ? copyId : null);
  }

  Future<LoadoutWriteResult> delete(String id) => _change(
        (loadouts) => loadouts.any((l) => l.id == id)
            ? _WriteLoadouts([for (final l in loadouts) if (l.id != id) l])
            : const _WriteNothing(LoadoutWriteResult.failed),
        () {
          _kept.remove(id);
          _loadoutsLog.info('loadout deleted', fields: {'loadout': id});
        },
      );

  /// Takes every mod of [groupId] out of loadout [id], an agent's members included, keeping the set it had for [undo] under the token it answers.
  /// An entry's group is that of the library mod standing for it, otherwise that of the character it was saved under.
  /// Answers [LoadoutWriteResult.saved] and no token, without writing, when the group has no mod in the loadout.
  Future<({LoadoutWriteResult result, int? undoToken})> removeGroup(String id, String groupId, List<ModInfo> library) {
    var removed = 0;
    return _keepingUndo(
      id,
      'take_out',
      (loadout) {
        final out = entriesByGroup(loadout.entries, library)[groupId] ?? const [];
        if (out.isEmpty) return null;
        removed = out.length;
        final outUids = {for (final entry in out) entry.uid};
        return loadout.copyWith(entries: List.unmodifiable([for (final e in loadout.entries) if (!outUids.contains(e.uid)) e]));
      },
      () => _loadoutsLog.info('character taken out', fields: {'loadout': id, 'group': groupId, 'mods': removed}),
    );
  }

  /// [_changeOne] for a change with Undo: what it replaced is kept as loadout [id]'s set for [undo], under a new token.
  Future<({LoadoutWriteResult result, int? undoToken})> _keepingUndo(
    String id,
    String kind,
    Loadout? Function(Loadout loadout) edit,
    void Function() log,
  ) async {
    Loadout? before;
    int? token;
    final result = await _changeOne(
      id,
      (loadout) {
        before = loadout;
        return edit(loadout);
      },
      () {
        token = ++_lastToken;
        _kept[id] = (token: token!, kind: kind, entries: before!.entries, savedAt: before!.savedAt);
        log();
      },
    );
    return (result: result, undoToken: token);
  }

  /// Applies [plan]'s `added` and `removed` to loadout [id]; the mods it leaves out play no part.
  /// Answers [LoadoutWriteResult.saved] without writing when the plan changes nothing.
  Future<LoadoutWriteResult> addMods(String id, AddToLoadoutPlan plan) {
    var added = 0, removed = 0;
    return _changeOne(
      id,
      (loadout) {
        final removedUids = {for (final entry in plan.removed) entry.uid};
        final kept = [for (final e in loadout.entries) if (!removedUids.contains(e.uid)) e];
        final uids = {for (final e in kept) e.uid};
        final entries = [for (final mod in plan.added) if (mod.uid != null && uids.add(mod.uid!)) entryOf(mod)];
        added = entries.length;
        removed = loadout.entries.length - kept.length;
        if (added == 0 && removed == 0) return null;
        return loadout.copyWith(entries: List.unmodifiable([...kept, ...entries]));
      },
      () {
        _kept.remove(id);
        _loadoutsLog.info('mods added', fields: {'loadout': id, 'added': added, 'removed': removed});
      },
    );
  }

  /// Writes back the set and save time the change [token] names replaced in loadout [id].
  /// Answers [LoadoutWriteResult.nothingToUndo] once that set is no longer the loadout's kept one.
  Future<LoadoutWriteResult> undo(String id, int token) {
    _KeptSet? kept;
    return _changeOne(
      id,
      (loadout) => loadout.copyWith(entries: kept!.entries, savedAt: kept!.savedAt),
      () {
        _kept.remove(id);
        _loadoutsLog.info('loadout undone', fields: {'loadout': id, 'kind': kept!.kind});
      },
      refuse: (_) => (kept = _current(id, token)) == null ? LoadoutWriteResult.nothingToUndo : null,
    );
  }

  /// Runs [change] on the stored loadouts once every change before it has ended, and writes the list it answers.
  /// [onSaved] runs once that list is written.
  Future<LoadoutWriteResult> _change(_LoadoutsChange Function(List<Loadout> loadouts) change, void Function() onSaved) =>
      _queue.run(() async {
        final read = await future;
        if (read is! LoadoutsReadOk) return LoadoutWriteResult.unreadable;
        switch (change(read.loadouts)) {
          case _WriteNothing(:final result):
            return result;
          case _WriteLoadouts(:final loadouts):
            if (!await ref.read(loadoutStoreProvider).write(loadouts)) return LoadoutWriteResult.failed;
            state = AsyncData(LoadoutsReadOk(loadouts));
            onSaved();
            return LoadoutWriteResult.saved;
        }
      });

  /// [_change] for one stored loadout, [edit] answering it changed, or null when nothing changes and nothing is written.
  /// [refuse], run first, answers a result to give without writing, or null to go on.
  Future<LoadoutWriteResult> _changeOne(
    String id,
    Loadout? Function(Loadout loadout) edit,
    void Function() onSaved, {
    LoadoutWriteResult? Function(List<Loadout> loadouts)? refuse,
  }) =>
      _change((loadouts) {
        if (refuse?.call(loadouts) case final refused?) return _WriteNothing(refused);
        final loadout = loadouts.where((l) => l.id == id).firstOrNull;
        if (loadout == null) return const _WriteNothing(LoadoutWriteResult.failed);
        final edited = edit(loadout);
        if (edited == null) return const _WriteNothing(LoadoutWriteResult.saved);
        return _WriteLoadouts([for (final l in loadouts) l.id == id ? edited : l]);
      }, onSaved);

  /// Refuses [name] when it is empty, or when another stored loadout than [except] has it, ignoring case.
  static LoadoutWriteResult? _nameRefusal(List<Loadout> loadouts, String name, {String? except}) {
    if (name.isEmpty) return LoadoutWriteResult.nameEmpty;
    final lower = name.toLowerCase();
    if (loadouts.any((l) => l.id != except && l.name.toLowerCase() == lower)) return LoadoutWriteResult.nameTaken;
    return null;
  }

  /// Whether [a] and [b] hold the same set, in any order: the same uids, each with the same stored fields.
  static bool _sameEntries(List<LoadoutEntry> a, List<LoadoutEntry> b) {
    final inA = {for (final e in a) e.uid: e.toJson()};
    final inB = {for (final e in b) e.uid: e.toJson()};
    return inA.length == inB.length && inB.entries.every((e) => mapEquals(inA[e.key], e.value));
  }
}

/// One snapshot and the origin block its copy of the sidecar holds, which says the file the mod was at then. The
/// origin is null when that sidecar is missing or unreadable.
typedef SnapshotEntry = ({ModSnapshot snapshot, ModOrigin? origin});

/// A mod's snapshots by uid, newest first, each with the origin it was taken at: the History tab's installed files.
///
/// Rebuilt whenever [modBackupsProvider] is invalidated, which every write that takes or deletes a snapshot does.
final modSnapshotsProvider = FutureProvider.autoDispose.family<List<SnapshotEntry>, String>((ref, uid) async {
  ref.watch(modBackupsProvider);
  final snapshots = await ref.read(snapshotServiceProvider).list(uid);
  final sidecars = ModMetadataService();
  return [
    for (final snapshot in snapshots)
      (
        snapshot: snapshot,
        origin: (await sidecars.read(p.join(snapshot.directory.path, 'files')))?.origin,
      ),
  ];
});

/// A mod's snapshots by uid, newest first, read from their manifests alone: what an update run's Undo checks before it is offered.
/// Rebuilt with [modBackupsProvider], as [modSnapshotsProvider] is. It watches the future, which changes once for each
/// invalidation where the value changes twice, so every row reads its list once.
final modSnapshotListProvider = FutureProvider.autoDispose.family<List<ModSnapshot>, String>((ref, uid) {
  ref.watch(modBackupsProvider.future);
  return ref.read(snapshotServiceProvider).list(uid);
});

/// Asks GitHub whether the app has a newer release. Overridden in tests with one that has no network.
final appUpdateServiceProvider = Provider<AppUpdateService>((ref) => AppUpdateService());

/// Whether the app asks GitHub at its start for a newer version of itself: the switch in Settings > About.
final appUpdateCheckOnLaunchProvider = StateProvider<bool>((ref) => true);

/// The answer to the last check for a newer version of the app, at the start or from About, kept for the session.
/// Null until the first one (`docs/app-updates.md`).
final appUpdateResultProvider = StateProvider<AppUpdateResult?>((ref) => null);

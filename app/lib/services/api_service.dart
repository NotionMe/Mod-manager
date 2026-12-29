import 'dart:ui';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:zenith/core/palette.dart' show Accent, OwnAccent;
import 'package:zenith/utils/state_providers.dart';
import 'package:zenith/utils/theme_setting.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/character_info.dart';
import '../utils/dev_sandbox.dart';
import 'backup/retention.dart' show clampSnapshotsToKeep;
import 'config_service.dart';
import 'ini_key_editor.dart' show IniFileWrite, IniKeyEdit, IniKeyState;
import 'log/log_setup.dart';
import 'log/logger.dart';
import '../models/gamebanana/gb_enums.dart';
import 'gamebanana/content_filter.dart';
import 'mod_manager_service.dart';
import 'platform_service.dart' show NetworkLinkRefused;
import 'platform_service_factory.dart';
import 'shader_fixes/shader_fixes_service.dart';
import 'shader_fixes/zzmi_layout.dart';

/// A library or ZZMI [folder] that is refused, with the words of the error that says so.
sealed class FolderRefused implements Exception {
  const FolderRefused(this.folder);
  final String folder;

  String get titleKey;
  String get bodyKey;

  /// What [bodyKey] has to fill.
  Map<String, String> get bodyParams => {'folder': folder};
}

/// A save refused because the Mod library [folder] would overlap ZZMI's Mods folder, where the links go, as
/// [overlap] says.
class LibraryOverlapsLinksFolder extends FolderRefused {
  const LibraryOverlapsLinksFolder(super.folder, this.overlap);
  final LibraryOverlap overlap;

  @override
  String get titleKey => 'settings.library_is_links_folder_title';

  /// Worded for [overlap].
  @override
  String get bodyKey => switch (overlap) {
        LibraryOverlap.same => 'settings.library_is_links_folder_body',
        LibraryOverlap.leadsTo => 'settings.library_leads_to_links_folder',
        LibraryOverlap.inside => 'settings.library_inside_links_folder',
        LibraryOverlap.contains => 'settings.library_holds_links_folder',
      };

  @override
  String toString() => 'the Mod library cannot overlap ZZMI\'s Mods folder (${overlap.name}): $folder';
}

/// A library or ZZMI [folder] refused because a development build only uses folders inside its sandbox [root].
class OutsideDevSandbox extends FolderRefused {
  const OutsideDevSandbox(super.folder, this.root);
  final String root;

  @override
  String get titleKey => 'settings.outside_dev_sandbox_title';

  @override
  String get bodyKey => 'settings.outside_dev_sandbox_body';

  @override
  Map<String, String> get bodyParams => {...super.bodyParams, 'root': root};

  @override
  String toString() => 'a development build only uses folders inside $root: $folder';
}

final Logger _log = Logger('config');

/// API сервіс для роботи з модами
class ApiService {
  static ModManagerService? _modManager;
  static ConfigService? _configService;
  static ProviderContainer? _container;

  /// Whether building the real services is forbidden — see
  /// [refuseRealLibraryInTests].
  static bool _refuseRealLibrary = false;

  static const String _reachedTheRealLibrary =
      'ApiService reached the real <appData>/config.json from a test. '
      'Mount a library with TempLibrary.create() (test/support/temp_library.dart), '
      'or override the provider this widget reads.';

  static Future<void> initialize({ProviderContainer? container}) async {
    if (_configService == null) {
      if (_refuseRealLibrary) throw StateError(_reachedTheRealLibrary);
      // The platform store is a file outside the sandbox, so a development build keeps its settings only in the
      // sandbox's config.json.
      if (DevSandbox.isActive) SharedPreferencesStorePlatform.instance = InMemorySharedPreferencesStore.empty();
      final prefs = await SharedPreferences.getInstance();
      _configService = ConfigService(prefs);
      await _configService!.loadFromFile();
      if (DevSandbox.isActive && await dropPathsOutsideSandbox(_configService!)) {
        _log.warning('folders outside the development sandbox cleared', fields: {'sandbox': DevSandbox.rootPath});
      }
    }

    if (container != null) {
      _container = container;
      final localeCode = _configService?.language ?? 'en';
      _container!
          .read(localeProvider.notifier)
          .state = Locale(localeCode);
      _container!.read(modSortProvider.notifier).state = ModSort.values
          .firstWhere(
            (e) => e.name == _configService!.sortMode,
            orElse: () => ModSort.added,
          );
      // Parsed rather than looked up: an unrecognised stored value has to
      // degrade to `blur`, never to `show`.
      _container!.read(contentFilterProvider.notifier).state =
          ContentFilterMode.parse(_configService!.contentFilter);
      // A value this build doesn't know, or a sort the menu doesn't offer, falls
      // back rather than failing startup.
      _container!.read(marketplaceSortProvider.notifier).state =
          parseMarketplaceSort(_configService!.marketplaceSort);
      _container!.read(marketplaceHideInstalledProvider.notifier).state =
          _configService!.marketplaceHideInstalled;
      _container!.read(marketplaceTurnOnAfterInstallProvider.notifier).state =
          _configService!.marketplaceTurnOnAfterInstall;
      _container!.read(importTurnOnAfterProvider.notifier).state =
          _configService!.importTurnOnAfter;
      // Parsed rather than looked up, for the same reason as the filter above:
      // the key predates the setting and holds a palette name in a config any
      // older build wrote.
      _container!.read(themeModeProvider.notifier).state =
          parseThemeMode(_configService!.theme);
      _container!.read(accentProvider.notifier).state =
          Accent.parse(_configService!.accent, _configService!.ownAccent);
      _container!.read(ownAccentProvider.notifier).state = OwnAccent.parse(_configService!.ownAccent);
      _container!.read(updateCheckOnLaunchProvider.notifier).state =
          _configService!.updateCheckOnLaunch;
      _container!.read(hideEmptyCharactersProvider.notifier).state = _configService!.hideEmptyCharacters;
      _container!.read(oneAtATimeDefaultProvider.notifier).state = _configService!.oneAtATimeDefault;
      _container!.read(snapshotsToKeepProvider.notifier).state = _configService!.snapshotsToKeep;
      _container!.read(remindF10Provider.notifier).state = _configService!.remindF10;
      _container!.read(appUpdateCheckOnLaunchProvider.notifier).state = _configService!.appUpdateCheckOnLaunch;
      _container!.read(modNotesProvider.notifier).state = _configService!.modNotes;
      _container!.read(modKeysProvider.notifier).state = _configService!.modKeyLabels;
      _container!.read(oneAtATimeProvider.notifier).state = _configService!.oneAtATime;
      _container!.read(fileLoggingProvider.notifier).state =
          _configService!.fileLogging;
      _container!.read(modsPathProvider.notifier).state =
          _configService!.modsPath ?? '';
      _container!.read(zzmiPathProvider.notifier).state =
          _configService!.zzmiPath ?? '';
      _container!.read(launchTargetProvider.notifier).state =
          _configService!.launchTarget;
      _container!.read(launchArgumentsProvider.notifier).state = _configService!.launchArguments;
      _container!.read(wineRunnerProvider.notifier).state = _configService!.wineRunner;
      _container!.read(winePrefixProvider.notifier).state = _configService!.winePrefix;
      _container!.read(wineUseUmuProvider.notifier).state = _configService!.wineUseUmu;
    }

    _modManager ??= ModManagerService(_configService!);
  }

  /// **Points this facade at a library the caller owns**, so nothing reaches the
  /// real `<appData>/config.json`.
  ///
  /// Everything here is static and [initialize] builds its singletons on first
  /// use — a `ConfigService` over `<appData>/config.json` and a
  /// `ModManagerService` over whatever library that file names. So a test that
  /// runs any flow touching this class rewrites the developer's own library
  /// paths, active-mod list, language and sort order. That is the reason the
  /// dialogs that *write* have no coverage above the service layer, which is
  /// exactly where the confirmation, the rescan and the notification live.
  ///
  /// [config] is a **real** `ConfigService` over a temp directory, not a stub
  /// that does nothing. What these flows do is write files, so a config that
  /// swallowed its writes would remove the only thing worth asserting; the
  /// substitution is *where* it writes, never *whether*. See
  /// `test/support/temp_library.dart`, which builds one and installs it.
  ///
  /// Always paired with [resetForTests] in a tear-down: the fields are static,
  /// so a library left installed outlives the test that made it and the next
  /// test writes into a directory that has been deleted.
  ///
  /// [service] is the caller's own manager, whose shader-fixes record is in its
  /// temp folder. Required: the facade's own default would use the developer's
  /// real `<appData>/shader_fixes.json`.
  @visibleForTesting
  static void useLibraryForTests(ConfigService config, {required ModManagerService service}) {
    _configService = config;
    // Replaced rather than kept: a manager built over the previous test's config
    // still holds that test's temp paths, and `??=` in [initialize] would keep it.
    _modManager = service;
    _container = null;
  }

  /// Lets [initialize] build the real services again, for a test of startup itself over a temp app-data folder.
  @visibleForTesting
  static void allowInitializeForTests() => _refuseRealLibrary = false;

  /// Forgets an installed test library, so the next caller builds the real one.
  @visibleForTesting
  static void resetForTests() {
    _configService = null;
    _modManager = null;
    _container = null;
  }

  /// **Makes reaching the real library a failure instead of a quiet read.**
  ///
  /// Armed once per test isolate from `test/flutter_test_config.dart`, which
  /// Flutter runs before `main()` in every file under `test/`. From then on
  /// [initialize] throws unless [useLibraryForTests] has installed one, or [allowInitializeForTests] has lifted this.
  ///
  /// It exists because [useLibraryForTests] is opt-in and this is not. Several
  /// providers reach this facade — `installedModsIndexProvider` calls
  /// [getMods], `modManagerServiceProvider` calls [getModManagerService] — so
  /// any widget test that mounts something watching one of those, and does not
  /// know to substitute a library, reads the developer's own `config.json` and
  /// scans their real mod folder. Nothing about that looks like a failure: the
  /// test passes, slowly, against data no other machine has.
  ///
  /// So the rule is enforced where it cannot be forgotten rather than written
  /// down and hoped for. The message names the fix, because the stack trace
  /// points at a provider and not at the missing set-up.
  @visibleForTesting
  static void refuseRealLibraryInTests() {
    _refuseRealLibrary = true;
  }

  static Future<List<ModInfo>> getMods() async {
    try {
      await initialize();
      return await _modManager!.getModsInfo();
    } catch (e) {
      throw Exception('Помилка отримання модів: $e');
    }
  }

  /// Publishes what is kept by folder name, after a rename or a delete moved or removed it.
  static void _publishModNames() {
    _container?.read(modNotesProvider.notifier).state = _configService!.modNotes;
    _container?.read(modKeysProvider.notifier).state = _configService!.modKeyLabels;
  }

  /// Renames a mod's folder, migrating its active/favorite/note/category state and
  /// the active link. Returns false on collision or failure.
  static Future<bool> renameMod(String oldName, String newName) async {
    try {
      await initialize();
      final renamed = await _modManager!.renameMod(oldName, newName);
      // The note moved with the rename; the provider still has it under the old name.
      if (renamed) _publishModNames();
      return renamed;
    } on RenameRefused {
      rethrow;
    } on RenameFolderFailed {
      rethrow;
    } on RenameLinkFailed catch (failure) {
      if (failure.renamed) _publishModNames();
      rethrow;
    } catch (e) {
      throw Exception('Помилка перейменування моду: $e');
    }
  }

  /// Deletes a mod: its folder goes to the system trash, and its active link and config state go with it, and its
  /// saved versions when [deleteSnapshots] says so. [forGood] deletes the folder from the disk instead.
  static Future<DeleteOutcome> deleteMod(String modId, {bool deleteSnapshots = true, bool forGood = false}) async {
    try {
      await initialize();
      final outcome = await _modManager!.deleteMod(modId, deleteSnapshots: deleteSnapshots, forGood: forGood);
      if (outcome.deleted) _publishModNames();
      return outcome;
    } catch (e) {
      throw Exception('Failed to delete the mod: $e');
    }
  }

  /// Opens a mod's folder in the system file manager. Returns false on failure.
  static Future<bool> openModFolder(String modId) async {
    try {
      await initialize();
      return await _modManager!.openModFolder(modId);
    } catch (e) {
      throw Exception('Помилка відкриття папки моду: $e');
    }
  }

  /// Reads rich-text HTML from the system clipboard, or null if none. Used to
  /// paste formatted text into the description editors as markdown.
  static Future<String?> getClipboardHtml() async {
    try {
      return await PlatformServiceFactory.getInstance().getClipboardHtml();
    } catch (e) {
      return null;
    }
  }

  /// Turns [modId] on, after turning every mod in [switchOff] off: the enable a character's One at a time switch
  /// asks for (`docs/library-screen.md` §10).
  ///
  /// The dry run comes first, so a refused enable throws [ShaderPlacementRefused] before anything changes. A link
  /// refused for leading to a network folder throws [NetworkLinkRefused], with the mod off. A mod in
  /// [switchOff] that will not turn off stops the enable, rather than leaving two on under a switch that says one.
  ///
  /// False means the enable failed: a link could not be made or removed. Mods in [switchOff] may be off by then, so
  /// the caller reports the failure and reads the disk again.
  ///
  /// [whileWritten] is asked, after the dry run and before each mod in [switchOff] is turned off, whether that mod's
  /// folder is being written; the caller marks it there so the write leaves it off. Such a mod's link may already be
  /// gone, taken out by the write, so failing to remove it doesn't stop the enable.
  static Future<bool> enableMod(
    String modId, {
    Iterable<String> switchOff = const [],
    bool Function(String other)? whileWritten,
  }) async {
    try {
      await initialize();
      await _modManager!.checkActivation(modId);
      if (!await _switchOff(switchOff, whileWritten)) return false;
      return await _modManager!.activateMod(modId);
    } on ShaderPlacementRefused {
      rethrow;
    } on NetworkLinkRefused {
      rethrow;
    } catch (e) {
      throw Exception('Could not turn the mod on: $e');
    }
  }

  /// Turns every mod in [modIds] off, in order, stopping at the first that will not: what [enableMod] does with its
  /// `switchOff`, for a caller that turns the mods off on their own. [whileWritten] works as there, so a mod being
  /// written counts as off even when its link can't be removed.
  static Future<bool> switchOffMods(Iterable<String> modIds, {bool Function(String other)? whileWritten}) async {
    try {
      await initialize();
      return await _switchOff(modIds, whileWritten);
    } catch (e) {
      throw Exception('Could not turn the mods off: $e');
    }
  }

  static Future<bool> _switchOff(Iterable<String> modIds, bool Function(String other)? whileWritten) async {
    for (final other in modIds) {
      final written = whileWritten?.call(other) ?? false;
      if (!await _modManager!.deactivateMod(other) && !written) return false;
    }
    return true;
  }

  /// False when the link could not be removed.
  static Future<bool> disableMod(String modId) async {
    try {
      await initialize();
      return await _modManager!.deactivateMod(modId);
    } catch (e) {
      throw Exception('Could not turn the mod off: $e');
    }
  }

  /// Saves the note the user wrote on [modId], and publishes it. Empty text removes it.
  static Future<bool> setModNote(String modId, String note) async {
    await initialize();
    final saved = await _configService!.setModNote(modId, note);
    if (saved) _container?.read(modNotesProvider.notifier).state = _configService!.modNotes;
    return saved;
  }

  /// Saves whether turning one of [groupId]'s mods on turns the others off, and publishes it.
  static Future<bool> setOneAtATime(String groupId, bool on) async {
    await initialize();
    final saved = await _configService!.setOneAtATime(groupId, on);
    if (saved) _container?.read(oneAtATimeProvider.notifier).state = _configService!.oneAtATime;
    return saved;
  }

  static Future<String> clearAll() async {
    try {
      await initialize();
      final mods = await _modManager!.getModsInfo();
      int deactivated = 0;

      for (final mod in mods) {
        if (mod.isActive) {
          await _modManager!.deactivateMod(mod.id);
          deactivated++;
        }
      }

      return 'Деактивовано $deactivated модів';
    } catch (e) {
      throw Exception('Помилка очищення: $e');
    }
  }

  static Future<Map<String, String>> getConfig() async {
    try {
      await initialize();
      return {
        'mods_path': _configService!.modsPath ?? '',
        'zzmi_path': _configService!.zzmiPath ?? '',
        'save_mods_path': _configService!.saveModsPath ?? '',
        'language': _configService!.language,
      };
    } catch (e) {
      throw Exception('Помилка отримання конфігурації: $e');
    }
  }

  static Future<void> setLanguage(String languageCode) async {
    await initialize();
    await _configService!.setLanguage(languageCode);
    _container?.read(localeProvider.notifier).state = Locale(languageCode);
  }

  /// Persists the mods sort mode so it is restored on the next launch.
  static Future<void> saveSortMode(ModSort sort) async {
    await initialize();
    await _configService!.setSortMode(sort.name);
  }

  /// Persists the marketplace content filter and applies it immediately.
  static Future<void> setContentFilter(ContentFilterMode mode) async {
    await initialize();
    await _configService!.setContentFilter(mode.wire);
    _container?.read(contentFilterProvider.notifier).state = mode;
  }

  /// Persists the marketplace browse sort so the next launch starts on it.
  ///
  /// Stores the enum `name`, not the GameBanana `_sSort` string — see
  /// `GbModSort.byName`.
  static Future<void> setMarketplaceSort(GbModSort sort) async {
    await initialize();
    await _configService!.setMarketplaceSort(sort.name);
    _container?.read(marketplaceSortProvider.notifier).state = sort;
  }

  /// Persists Browse's Hide installed switch and applies it.
  static Future<void> setMarketplaceHideInstalled(bool hide) async {
    await initialize();
    await _configService!.setMarketplaceHideInstalled(hide);
    _container?.read(marketplaceHideInstalledProvider.notifier).state = hide;
  }

  /// Persists the mod page's Turn on after installing switch and applies it.
  static Future<void> setMarketplaceTurnOnAfterInstall(bool turnOn) async {
    await initialize();
    await _configService!.setMarketplaceTurnOnAfterInstall(turnOn);
    _container?.read(marketplaceTurnOnAfterInstallProvider.notifier).state = turnOn;
  }

  /// Persists the import review's Turn on after import switch and applies it.
  static Future<void> setImportTurnOnAfter(bool turnOn) async {
    await initialize();
    await _configService!.setImportTurnOnAfter(turnOn);
    _container?.read(importTurnOnAfterProvider.notifier).state = turnOn;
  }

  /// Persists the theme choice and applies it immediately.
  ///
  /// Stores the `ThemeMode` name, which is what `parseThemeMode` reads back.
  static Future<void> setThemeMode(ThemeMode mode) async {
    await initialize();
    await _configService!.setTheme(mode.name);
    _container?.read(themeModeProvider.notifier).state = mode;
  }

  /// Persists what the Launch game button starts.
  static Future<void> setLaunchTarget(String target) async {
    await initialize();
    await _configService!.setLaunchTarget(target);
    _container?.read(launchTargetProvider.notifier).state = target;
  }

  /// Persists what Launch game passes the launcher. Null goes back to the default.
  static Future<void> setLaunchArguments(String? arguments) async {
    await initialize();
    await _configService!.setLaunchArguments(arguments);
    _container?.read(launchArgumentsProvider.notifier).state = _configService!.launchArguments;
  }

  /// Persists the Wine or Proton that runs the launcher on Linux.
  static Future<void> setWineRunner(String runner) async {
    await initialize();
    await _configService!.setWineRunner(runner);
    _container?.read(wineRunnerProvider.notifier).state = runner;
  }

  /// Persists the Wine prefix the launcher runs in on Linux.
  static Future<void> setWinePrefix(String prefix) async {
    await initialize();
    await _configService!.setWinePrefix(prefix);
    _container?.read(winePrefixProvider.notifier).state = prefix;
  }

  /// Persists whether a Proton runner starts through umu-launcher on Linux.
  static Future<void> setWineUseUmu(bool useUmu) async {
    await initialize();
    await _configService!.setWineUseUmu(useUmu);
    _container?.read(wineUseUmuProvider.notifier).state = useUmu;
  }

  /// Persists the accent, and with [OwnAccent] its colour too. The one who picked it has applied it already: a save that
  /// ends while the next colour is being picked must not put an older one back.
  static Future<void> setAccent(Accent accent) async {
    await initialize();
    await _configService!.setAccent(accent.stored, own: accent is OwnAccent ? accent.code : null);
  }

  /// Persists whether the update check runs on its own at startup.
  ///
  /// Checking only. Nothing here consents to an update being *applied* — that
  /// stays a thing the user presses, per `docs/applying-updates.md` §7.
  static Future<void> setUpdateCheckOnLaunch(bool enabled) async {
    await initialize();
    await _configService!.setUpdateCheckOnLaunch(enabled);
    _container?.read(updateCheckOnLaunchProvider.notifier).state = enabled;
  }

  /// Persists whether turning a mod on turns its character's other mods off, for characters the user hasn't switched.
  static Future<void> setOneAtATimeDefault(bool enabled) async {
    await initialize();
    // Published before the write, as for the other settings a press can repeat quickly.
    _container?.read(oneAtATimeDefaultProvider.notifier).state = enabled;
    await _configService!.setOneAtATimeDefault(enabled);
  }

  /// Persists how many saved versions each mod keeps.
  static Future<void> setSnapshotsToKeep(int count) async {
    await initialize();
    // Published before the write, so a press made while an earlier write is still running isn't overwritten by it.
    _container?.read(snapshotsToKeepProvider.notifier).state = clampSnapshotsToKeep(count);
    await _configService!.setSnapshotsToKeep(count);
  }

  /// Persists whether a mod turned on or off while the game runs says to press F10.
  static Future<void> setRemindF10(bool enabled) async {
    await initialize();
    _container?.read(remindF10Provider.notifier).state = enabled;
    await _configService!.setRemindF10(enabled);
  }

  /// Persists whether the app asks GitHub at its start for a newer version of itself.
  static Future<void> setAppUpdateCheckOnLaunch(bool enabled) async {
    await initialize();
    _container?.read(appUpdateCheckOnLaunchProvider.notifier).state = enabled;
    await _configService!.setAppUpdateCheckOnLaunch(enabled);
  }

  /// Persists whether the Library's character list hides the rows with no mods.
  static Future<void> setHideEmptyCharacters(bool hide) async {
    await initialize();
    await _configService!.setHideEmptyCharacters(hide);
    _container?.read(hideEmptyCharactersProvider.notifier).state = hide;
  }

  /// Persists the setting **and applies it now**, in that order.
  ///
  /// Writing first means a crash between the two leaves the file matching what
  /// the user asked for on the next launch, which is the half that lasts.
  static Future<void> setFileLogging(bool enabled) async {
    await initialize();
    await _configService!.setFileLogging(enabled);
    _container?.read(fileLoggingProvider.notifier).state = enabled;
    applyFileLogging(enabled);
  }

  /// Saves both paths. A changed library has the links into the old one pointed at it
  /// ([ModManagerService.relinkLibrary]); returns the mods whose links could not be.
  ///
  /// Throws [OutsideDevSandbox] or [LibraryOverlapsLinksFolder], saving nothing, when a development build is given a
  /// folder outside its sandbox, or when the library would be, be within or hold ZZMI's Mods folder, by its path or
  /// through a link ([libraryOverlap]). [networkRefused] gets the mods among those whose link was refused for leading
  /// to a network folder ([NetworkLinkRefused]).
  static Future<List<String>> updateConfig({
    required String modsPath,
    required String zzmiPath,
    Set<String>? networkRefused,
  }) async {
    await refuseOverlappingLibrary(modsPath, zzmiPath);
    try {
      await initialize();
      final previousLibrary = _configService!.modsPath ?? '';
      await _configService!.setPaths(modsPath, zzmiPath);
      final notRelinked = previousLibrary.isEmpty || modsPath.isEmpty
          ? const <String>[]
          : await _modManager!.relinkLibrary(previousLibrary, modsPath, networkRefused: networkRefused);
      _publishPaths(modsPath, zzmiPath);
      return notRelinked;
    } catch (e) {
      throw Exception('Помилка оновлення конфігурації: $e');
    }
  }

  /// Saves both paths and re-points no link: first run's save, which has no library before it, even when an earlier
  /// Continue of its own saved one (`docs/first-run.md` §1). First run checks the overlap
  /// itself with [refuseOverlappingLibrary] before it makes the folder, so this doesn't check it again.
  static Future<void> setFirstRunPaths({required String modsPath, required String zzmiPath}) async {
    await initialize();
    await _configService!.setPaths(modsPath, zzmiPath);
    _publishPaths(modsPath, zzmiPath);
  }

  /// Throws [OutsideDevSandbox] when a development build is given a folder outside its sandbox
  /// ([refuseOutsideSandbox]), and [LibraryOverlapsLinksFolder] when the library [modsPath] would be, be within or
  /// hold ZZMI's Mods folder in [zzmiPath] ([libraryOverlap]). An empty path is left to the path checks.
  static Future<void> refuseOverlappingLibrary(String modsPath, String zzmiPath) async {
    await refuseOutsideSandbox(modsPath, zzmiPath);
    if (modsPath.isEmpty || zzmiPath.isEmpty) return;
    final overlap = await libraryOverlap(modsPath, linksFolderIn(zzmiPath));
    if (overlap != null) throw LibraryOverlapsLinksFolder(modsPath, overlap);
  }

  /// Throws [OutsideDevSandbox] for the first of the library [modsPath] and the ZZMI folder [zzmiPath] that is
  /// outside the sandbox, the Mods and shader folders worked out from [zzmiPath] included, in a development build
  /// only. An empty path is left to the path checks.
  static Future<void> refuseOutsideSandbox(String modsPath, String zzmiPath) async {
    if (modsPath.isNotEmpty) await refuseFolderOutsideSandbox(modsPath);
    if (zzmiPath.isEmpty || !DevSandbox.isActive) return;
    final outside = await zzmiFolderOutsideSandbox(zzmiPath);
    if (outside != null) throw OutsideDevSandbox(outside, DevSandbox.rootPath);
  }

  /// Clears [config]'s library and ZZMI folder and reopens the first-run setup when either is outside the sandbox,
  /// the ZZMI folder's Mods and shader folders included ([zzmiFolderOutsideSandbox]). True when it cleared them.
  static Future<bool> dropPathsOutsideSandbox(ConfigService config) => config.dropPathsWhere(
        (path) async => !await DevSandbox.contains(path),
        zzmiRefused: (path) async => await zzmiFolderOutsideSandbox(path) != null,
      );

  /// The first of the ZZMI folder [zzmiPath], its Mods folder and its shader folder that is outside the sandbox, or
  /// null when all three are inside. A link or an absolute `override_directory` can put the last two elsewhere. They
  /// are worked out only once [zzmiPath] is inside, so nothing outside is listed or opened.
  static Future<String?> zzmiFolderOutsideSandbox(String zzmiPath) async {
    if (!await DevSandbox.contains(zzmiPath)) return zzmiPath;
    final links = linksFolderIn(zzmiPath);
    if (!await DevSandbox.contains(links)) return links;
    final shaders = await shaderFolderIn(zzmiPath);
    if (shaders != null && !await DevSandbox.contains(shaders)) return shaders;
    return null;
  }

  /// Throws [OutsideDevSandbox] when [folder] is outside the sandbox, in a development build only.
  static Future<void> refuseFolderOutsideSandbox(String folder) async {
    if (DevSandbox.isActive && !await DevSandbox.contains(folder)) throw OutsideDevSandbox(folder, DevSandbox.rootPath);
  }

  static void _publishPaths(String modsPath, String zzmiPath) {
    // Repointing the library has to reach the providers that derive from it,
    // or the Storage section keeps measuring the folder that was set at launch.
    _container?.read(modsPathProvider.notifier).state = modsPath;
    _container?.read(zzmiPathProvider.notifier).state = zzmiPath;
    // An unchanged path doesn't rebuild the check, and ZZMI may have been installed into it since.
    _container?.invalidate(zzmiFoundProvider);
    _container?.invalidate(xxmiLauncherProvider);
  }

  /// Persists a mod's editable metadata (description, source URL, tags,
  /// character, images) into its in-folder sidecar.
  static Future<bool> updateMod(ModInfo mod) async {
    try {
      await initialize();
      return await _modManager!.saveModMetadata(mod);
    } catch (e) {
      throw Exception('Помилка оновлення моду: $e');
    }
  }

  /// Sets a mod's character assignment (writes the in-folder sidecar and
  /// mirrors to config.json for backward compatibility). Without [member] the mod is filed under the whole agent.
  static Future<bool> setModCharacter(String modId, String characterId, {String? member}) async {
    try {
      await initialize();
      return await _modManager!.setModCharacter(modId, characterId, member: member);
    } catch (e) {
      throw Exception('Помилка оновлення персонажа моду: $e');
    }
  }

  /// Drops cached keybinds for a mod (call after editing its .ini).
  static Future<void> invalidateKeybinds(String modId) async {
    await initialize();
    _modManager!.invalidateKeybinds(modId);
  }

  /// The app's own key comments in each `.ini` of [modId] (`docs/key-editing.md` §5).
  static Future<Map<String, IniKeyState>> inspectKeyFiles(String modId) async {
    await initialize();
    return _modManager!.inspectKeyFiles(modId);
  }

  /// Writes [edits], by file, into [modId]'s `.ini` files. The caller holds the mod in `whileWritingMod`.
  static Future<List<IniFileWrite>> writeKeyFiles(String modId, Map<String, List<IniKeyEdit>> edits) async {
    await initialize();
    return _modManager!.writeKeyFiles(modId, edits);
  }

  /// Saves the names given to [modId]'s keys, and publishes them. An empty map removes them.
  static Future<bool> setModKeyLabels(String modId, Map<String, String> labels) async {
    await initialize();
    final saved = await _configService!.setModKeyLabels(modId, labels);
    if (saved) _container?.read(modKeysProvider.notifier).state = _configService!.modKeyLabels;
    return saved;
  }

  static Future<ConfigService> getConfigService() async {
    await initialize();
    return _configService!;
  }

  /// Builds the service on first use. Widgets read `modManagerServiceProvider`
  /// instead, which is the one place this is called.
  static Future<ModManagerService> getModManagerService() async {
    await initialize();
    return _modManager!;
  }

  /// Перевіряє, чи це перший запуск додатку
  static Future<bool> isFirstRun() async {
    await initialize();
    return _configService!.isFirstRun;
  }

  /// Завершує початкове налаштування
  static Future<void> completeFirstRun() async {
    await initialize();
    await _configService!.setFirstRunComplete();
  }
}

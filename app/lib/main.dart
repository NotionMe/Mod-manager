import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:io';
import 'core/app_theme.dart';
import 'core/app_window.dart';
import 'core/constants.dart';
import 'core/font_licenses.dart';
import 'screens/addons/addons_screen.dart';
import 'screens/mods_screen.dart';
import 'screens/components/app_update_launch_check.dart';
import 'screens/components/download_queue_host.dart';
import 'screens/components/import_host.dart';
import 'screens/components/launch_update_check_host.dart';
import 'screens/components/library_actions_host.dart';
import 'screens/components/palette/command_palette_host.dart';
import 'screens/components/shader_fixes_notices.dart';
import 'screens/components/rescan_on_focus.dart';
import 'screens/settings_screen.dart';
import 'screens/shell/app_frame.dart';
import 'screens/shell/app_sidebar.dart';
import 'screens/shell/back_and_forward.dart';
import 'screens/shell/game_watch_host.dart';
import 'screens/shell/status_bar.dart';
import 'screens/first_run/first_run_flow.dart' show FirstRunSeams;
import 'screens/first_run/first_run_screen.dart';
import 'screens/loadouts/loadouts_screen.dart';
import 'screens/marketplace_screen.dart';
import 'utils/dev_sandbox.dart';
import 'utils/path_helper.dart';
import 'utils/state_providers.dart';
import 'services/api_service.dart';
import 'services/download/download_queue.dart';
import 'services/log/log_setup.dart';
import 'services/log/logger.dart';
import 'services/log/system_probe.dart';
import 'services/platform_service_factory.dart';
import 'services/writes_in_flight.dart';
import 'l10n/app_localizations.dart';

void main() async {
  // **Logging first, before the binding and the window.** Nothing here needs
  // Flutter — the app-data path is environment-based and the file opens
  // lazily — and everything after this line can fail, silently if nothing logs.
  // Only the app-data move comes before it, since the log file is in that folder.
  final moveError = PathHelper.moveOldAppData();
  final fileLogging = readFileLoggingFromDisk();
  Log.install(buildProductionRouter(fileLogging: fileLogging));
  if (moveError != null) Log.of('app').warning('could not move the app data of an older version', error: moveError);

  // The binding must be initialised in the **same zone** that guards `runApp`,
  // or the framework reports a zone mismatch and errors bypass the handler —
  // which is why everything below sits inside, rather than only `runApp`.
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    // After `ensureInitialized`, not before: the binding installs its own
    // `FlutterError.onError` in its constructor.
    installErrorHandlers();
    logStartupHeader(fileLogging: fileLogging);

    // A development build's sandbox folders are made after logging is up, so a failure here reaches the log. Logging
    // doesn't need them: a missing config reads as file logging on, and the file sink makes its own folder.
    if (DevSandbox.isActive) await DevSandbox.ensureLayout();

    await _startUp();

    // Unawaited, and after the UI is on its way up: this spawns processes to
    // ask what is installed, and the first frame must not wait on a
    // diagnostic. See `system_probe.dart`.
    unawaited(logSystemReport());
  }, (error, stack) {
    Log.of('zone').critical('unhandled error', error: error, stack: stack);
  });
}

Future<void> _startUp() async {
  // No webview platform to register any more: the marketplace is a native
  // GameBanana browser on both platforms, which is what removed the last
  // Windows-only initialisation step here.
  AppWindow.instance.open(
    size: Size(AppConstants.defaultWindowWidth.toDouble(), AppConstants.defaultWindowHeight.toDouble()),
    minimumSize: Size(AppConstants.minWindowWidth.toDouble(), AppConstants.minWindowHeight.toDouble()),
    hideTitleBar: !PlatformServiceFactory.getInstance().runnerHidesTitleBar,
    fitToScreen: PlatformServiceFactory.getInstance().opensOnPrimaryScreen,
  );

  registerFontLicenses();
  runApp(const ProviderScope(retry: noProviderRetry, child: MyApp()));
}

class MyApp extends ConsumerStatefulWidget {
  const MyApp({super.key});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> with WidgetsBindingObserver {
  bool _isFirstRun = true;
  bool _isLoading = true;
  bool _hasCheckedFirstRun = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The desktop switched between light and dark.
  ///
  /// Only a `system` theme choice acts on it, and `isDarkModeProvider` is where
  /// that is decided — this reports the desktop's answer and nothing else. The
  /// whole app follows one observer, so a screen never has to hold a
  /// `MediaQuery` to stay in step.
  @override
  void didChangePlatformBrightness() {
    super.didChangePlatformBrightness();
    ref.read(platformBrightnessProvider.notifier).state =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_hasCheckedFirstRun) {
      _hasCheckedFirstRun = true;
      _checkFirstRun();
    }
  }

  Future<void> _checkFirstRun() async {
    try {
      await _initialise();
    } catch (error, stack) {
      // Previously this left the spinner turning forever with nothing said
      // anywhere. It still leaves the spinner — recovering is a different
      // question — but the reason is now in the file.
      Log.of('app').critical('startup failed', error: error, stack: stack);
    }
  }

  Future<void> _initialise() async {
    await ApiService.initialize(container: ProviderScope.containerOf(context));
    // At launch, where nothing is queued yet, so every completed archive still
    // sitting in the downloads folder is one whose install never ran. Left
    // there, the next download of the same file promotes to `mod (2).rar` — and
    // that name becomes the mod's. Not awaited: it is housekeeping, and the
    // first run screen must not wait on a directory listing.
    ref.read(downloadServiceProvider).sweepCompletedDownloads();
    final isFirstRun = await ApiService.isFirstRun();
    if (mounted) {
      setState(() {
        _isFirstRun = isFirstRun;
        _isLoading = false;
      });
    }
  }

  Future<void> _onFirstRunComplete() async {
    await ApiService.completeFirstRun();
    ref.invalidate(libraryProvider);
    if (!mounted) return;
    setState(() {
      _isFirstRun = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = ref.watch(isDarkModeProvider);
    final accent = ref.watch(accentProvider);
    final locale = ref.watch(localeProvider);

    return MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('uk')],
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      onGenerateTitle: (context) => context.loc.t('app.title'),
      // The title bar, notifications and the focus ring sit above the navigator, around every page.
      builder: (context, child) => AppFrame(search: !_isLoading && !_isFirstRun, child: child!),
      home: AppHome(loading: _isLoading, firstRun: _isFirstRun, onFirstRunComplete: _onFirstRunComplete),
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(
        brightness: isDarkMode ? Brightness.dark : Brightness.light,
        accent: accent,
      ),
    );
  }
}

/// What the window shows: a spinner while the settings load, the first-run setup until it is complete, then the app.
class AppHome extends StatelessWidget {
  const AppHome({
    super.key,
    required this.loading,
    required this.firstRun,
    required this.onFirstRunComplete,
    this.firstRunSeams,
  });

  final bool loading;
  final bool firstRun;
  final VoidCallback onFirstRunComplete;

  /// What the setup reads and writes; the system's own by default.
  final FirstRunSeams? firstRunSeams;

  @override
  Widget build(BuildContext context) {
    // One guard over all three, so a bring-in during first run is waited for as an update is.
    return CloseWaitsForWrites(
      child: loading
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : firstRun
              ? FirstRunScreen(onComplete: onFirstRunComplete, seams: firstRunSeams)
              : const MainScreen(),
    );
  }
}

/// Holds the window open on close until the writes in flight ([WritesInFlight]) end, bounded, then exits.
class CloseWaitsForWrites extends ConsumerStatefulWidget {
  const CloseWaitsForWrites({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<CloseWaitsForWrites> createState() => _CloseWaitsForWritesState();
}

class _CloseWaitsForWritesState extends ConsumerState<CloseWaitsForWrites> {
  @override
  void initState() {
    super.initState();
    AppWindow.instance.onCloseRequested = _onCloseRequested;
  }

  @override
  void dispose() {
    AppWindow.instance.onCloseRequested = null;
    super.dispose();
  }

  bool _closing = false;

  Future<void> _onCloseRequested() async {
    // A second press while the first still waits.
    if (_closing) return;
    _closing = true;
    try {
      // A write killed part-way loses a folder, so closing starts no new write and waits for the ones in flight, bounded.
      // Downloads and waiting questions are not waited for.
      final writes = WritesInFlight.shared..close();
      if (writes.count > 0) {
        if (mounted) ref.read(appClosingProvider.notifier).state = true;
        final log = Log.of('app');
        log.info('closing waits for writes in flight', fields: {'writes': writes.count});
        if (!await writes.settle(kCloseWaitForWrites)) {
          log.warning('closed with writes in flight', fields: {'writes': writes.count});
        }
      }

      // The buffered tail of the log, on its way to disk before the process goes. Without this every clean exit loses its last seconds, which is the half of a session most worth reading.
      // Bounded, because a hung volume must not be able to stop the window closing.
      await Log.shutdown().timeout(
        const Duration(milliseconds: 250),
        onTimeout: () {},
      );
    } finally {
      // Gone from the screen at once, however long the process takes to end.
      try {
        AppWindow.instance.hide();
      } finally {
        exit(0);
      }
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The app once it is set up: the sidebar, the page it picked, and the status bar.
class MainScreen extends ConsumerWidget {
  const MainScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final destination = ref.watch(destinationProvider);

    // `DownloadQueueHost` wraps the whole screen, and **below** the `Navigator`
    // rather than beside it like `NotificationHost`: it finishes a background
    // download by installing it, which can raise a dialog, and `showDialog`
    // needs a `Navigator` ancestor. Here rather than inside a page because the
    // pages are disposed as the user moves between them — see the host itself.
    // `ImportHost` wraps it for the same reasons: an import outlives the Library page it was dropped on, and asks its questions in dialogs.
    // `LaunchUpdateCheckHost` wraps the screen for the same reason, and needs
    // it more: nobody pressed anything to start its pass, so there is no screen
    // it belongs to. It raises no dialog, so its position relative to the
    // `Navigator` does not matter. `LibraryActionsHost` runs the update check
    // the user starts from the Library, which outlives the page it was pressed
    // on and can end in a dialog. `ShaderRestartNoticeHost` is here because
    // placed shader files change from updates and deletes as well as toggles.
    // `CommandPaletteHost` is inside `LibraryActionsHost`, since a result it
    // runs, such as Check all for updates or Update N mods, reaches that host.
    return DownloadQueueHost(
      child: ImportHost(
        child: LaunchUpdateCheckHost(
          child: LibraryActionsHost(
            child: CommandPaletteHost(
              child: ShaderRestartNoticeHost(
                child: BackAndForward(
                  child: Scaffold(
                    body: Column(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              const AppSidebar(),
                              Expanded(
                                child: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 180),
                                  child: switch (destination) {
                                    // One key for the Library's views, so moving between them keeps the page and its mod page.
                                    AppDestination.characters ||
                                    AppDestination.allMods ||
                                    AppDestination.updates => const ModsScreen(key: ValueKey('mods')),
                                    AppDestination.loadouts => const LoadoutsScreen(key: ValueKey('loadouts')),
                                    AppDestination.addons => const AddonsScreen(key: ValueKey('addons')),
                                    AppDestination.browse => const MarketplaceScreen(key: ValueKey('marketplace')),
                                    AppDestination.settings => const SettingsScreen(key: ValueKey('settings')),
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                        const AppStatusBar(),
                        // Draws nothing: reads the library again on return to the window.
                        const RescanOnWindowFocus(),
                        // Draws nothing: looks once for a newer version of the app.
                        const AppUpdateLaunchCheck(),
                        // Draws nothing: looks for the game, for Launch game.
                        const GameWatchHost(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

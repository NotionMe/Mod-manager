import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/button_working.dart';
import '../../l10n/app_localizations.dart';
import '../../services/api_service.dart';
import '../../services/log/logger.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import 'bring_in_step.dart';
import 'find_zzmi_step.dart';
import 'first_run_flow.dart';
import 'first_run_frame.dart';
import 'first_run_hero.dart';
import 'first_run_setup.dart';
import 'launch_step.dart';
import 'library_step.dart';
import 'welcome_step.dart';

final Logger _log = Logger('app');

/// The first-run setup (`docs/first-run.md`): the opening screen, then the frame with the step list and the current
/// step on the right.
///
/// It holds every step's answers, so Back keeps them, and writes nothing until the library step's Continue
/// ([writeFirstRunSetup]). [onComplete] runs on Open my library, Finish and Skip. [seams] replace what it reads from
/// the system and writes.
class FirstRunScreen extends ConsumerStatefulWidget {
  const FirstRunScreen({super.key, required this.onComplete, this.seams});

  final VoidCallback onComplete;
  final FirstRunSeams? seams;

  @override
  ConsumerState<FirstRunScreen> createState() => _FirstRunScreenState();
}

class _FirstRunScreenState extends ConsumerState<FirstRunScreen> {
  late final FirstRunSeams _seams = widget.seams ?? FirstRunSeams();
  late final FindZzmiModel _zzmi = FindZzmiModel(_seams);
  late final LaunchModel _launch = LaunchModel(_seams);
  late final LibraryModel _library = LibraryModel(_seams);
  late final BringInModel _bringIn = BringInModel(
    _seams.bringIn ?? BringInSource.of(ref.read(modManagerServiceProvider.future)),
  );
  late final List<FirstRunStep> _steps = FirstRunStep.stepsFor(launchesThroughWine: _seams.platform.launchesThroughWine);

  /// Whether the opening screen shows, which comes before the steps and isn't one of them.
  bool _hero = true;

  /// Whether the opening screen has been left, so its cards deal in only the first time it shows.
  bool _heroLeft = false;

  FirstRunStep _step = FirstRunStep.welcome;
  late String _language = ref.read(localeProvider).languageCode;

  /// Whether Set up launching was continued past rather than skipped.
  bool _launchKept = false;

  bool _writing = false;

  /// Why the last Continue wrote nothing, shown while the folder it was for is still selected.
  String? _writeError;
  LibraryChoice? _writeErrorFor;

  /// Whether Open my library, Finish or Skip has been pressed.
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    // The system's language when the app has it; a provider can't change while the first frame builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final system = _seams.systemLanguage();
      if (mounted && firstRunLanguages.containsKey(system) && system != _language) _pickLanguage(system);
    });
  }

  @override
  void dispose() {
    _zzmi.dispose();
    _launch.dispose();
    _library.dispose();
    _bringIn.dispose();
    super.dispose();
  }

  /// Goes to [step]. A folder picker the step left still has open answers into nothing.
  void _go(FirstRunStep step) {
    switch (_step) {
      case FirstRunStep.findZzmi:
        _zzmi.leave();
      case FirstRunStep.launching:
        _launch.leave();
      case FirstRunStep.library:
        _library.leave();
      case FirstRunStep.welcome || FirstRunStep.bringIn:
        break;
    }
    setState(() => _step = step);
  }

  bool get _hasLaunching => _steps.contains(FirstRunStep.launching);

  /// Open my library, Finish and Skip, once.
  void _complete() {
    if (_completed) return;
    _completed = true;
    widget.onComplete();
  }

  static const Map<FirstRunWritePart, String> _writeFailedKeys = {
    FirstRunWritePart.library: 'first_run.write_failed_library',
    FirstRunWritePart.paths: 'first_run.write_failed_paths',
    FirstRunWritePart.language: 'first_run.write_failed_language',
    FirstRunWritePart.launching: 'first_run.write_failed_launching',
  };

  /// Applies the language to the screen at once, so the rest of the setup reads in it; it is saved with the rest.
  void _pickLanguage(String code) {
    setState(() => _language = code);
    ref.read(localeProvider.notifier).state = Locale(code);
  }

  Future<void> _writeSetup(WorkSpan work) async {
    final loc = context.loc;
    final notify = context.notify;
    // The app's container, which outlives this screen.
    final container = ProviderScope.containerOf(context, listen: false);
    final chosen = _library.chosen!;
    // A pick that lands while this writes is not what was written.
    _library.leave();
    setState(() {
      _writing = true;
      _writeError = null;
    });
    final setup = FirstRunSetup(
      language: _language,
      zzmiPath: _zzmi.chosen!.path,
      libraryPath: chosen.path,
      launch: !_hasLaunching ? null : (_launchKept ? _launch.answers() : LaunchAnswers.defaults),
    );
    try {
      await work(() => writeFirstRunSetup(setup, _seams.writers));
      container.invalidate(libraryProvider);
      if (!mounted) return;
      setState(() => _writing = false);
      _go(FirstRunStep.bringIn);
    } on FolderRefused catch (refusal) {
      if (!mounted) return;
      setState(() {
        _writing = false;
        _writeError = loc.t(refusal.bodyKey, params: refusal.bodyParams);
        _writeErrorFor = chosen;
      });
    } catch (error, stack) {
      _log.warning('first run setup not saved', error: error, stack: stack);
      if (!mounted) return;
      setState(() => _writing = false);
      final failure = error is FirstRunWriteFailed ? error : FirstRunWriteFailed(FirstRunWritePart.paths, error);
      final title = loc.t('first_run.write_failed_title');
      final body = loc.t(_writeFailedKeys[failure.part]!, params: {'folder': chosen.path});
      notify.error(title, body: body, actions: [copyDetailsAction(loc, notify, title: title, body: '${failure.error}')]);
    }
  }

  Future<void> _runBringIn() async {
    final container = ProviderScope.containerOf(context, listen: false);
    await _bringIn.bringIn();
    container.invalidate(libraryProvider);
    if (mounted) setState(() {});
  }

  /// All set's Launching row: the Proton build and umu-launcher when it is used, or Set up later after Skip.
  String? _launchingSummary(AppLocalizations loc) {
    if (!_hasLaunching) return null;
    if (!_launchKept) return loc.t('first_run.bring_in.launch_later');
    final answers = _launch.answers();
    final build =
        (_launch.protons ?? const []).where((r) => r.path == answers.runner).firstOrNull?.name ?? answers.runner ?? '';
    return [build, if (answers.useUmu) loc.t('first_run.bring_in.umu')].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final total = _steps.length;
    if (_hero) {
      return Scaffold(
        body: FirstRunHero(
          total: total,
          language: _language,
          onLanguage: _pickLanguage,
          dealIn: !_heroLeft,
          onStart: () => setState(() {
            _hero = false;
            _heroLeft = true;
          }),
        ),
      );
    }
    final number = _steps.indexOf(_step) + 1;
    final home = _seams.platform.homeDirectoryPath;
    final Widget page = switch (_step) {
      FirstRunStep.welcome => WelcomeStep(
        total: total,
        onBack: () => setState(() => _hero = true),
        onContinue: () => _go(FirstRunStep.findZzmi),
      ),
      FirstRunStep.findZzmi => FindZzmiStep(
        model: _zzmi,
        step: number,
        total: total,
        home: home,
        now: _seams.now,
        onBack: () => _go(FirstRunStep.welcome),
        onContinue: () => _go(_hasLaunching ? FirstRunStep.launching : FirstRunStep.library),
      ),
      FirstRunStep.launching => LaunchStep(
        model: _launch,
        zzmi: _zzmi.chosen!.path,
        step: number,
        total: total,
        platform: _seams.platform,
        now: _seams.now,
        onBack: () => _go(FirstRunStep.findZzmi),
        onSkip: () {
          _launchKept = false;
          _go(FirstRunStep.library);
        },
        onContinue: () {
          _launchKept = true;
          _go(FirstRunStep.library);
        },
      ),
      FirstRunStep.library => LibraryStep(
        model: _library,
        zzmi: _zzmi.chosen!.path,
        step: number,
        total: total,
        home: home,
        error: _writeError,
        errorFor: _writeErrorFor,
        writing: _writing,
        onBack: () => _go(_hasLaunching ? FirstRunStep.launching : FirstRunStep.findZzmi),
        onContinue: _writeSetup,
      ),
      FirstRunStep.bringIn => BringInStep(
        model: _bringIn,
        step: number,
        total: total,
        library: _library.chosen!.path,
        zzmi: _zzmi.chosen!.path,
        home: home,
        launching: _launchingSummary(context.loc),
        onBack: () => _go(FirstRunStep.library),
        onBringIn: _runBringIn,
        onFinish: _complete,
      ),
    };
    return Scaffold(
      body: FirstRunFrame(
        steps: _steps,
        current: _step,
        finished: _bringIn.phase == BringInPhase.done,
        child: KeyedSubtree(key: ValueKey(_step), child: page),
      ),
    );
  }
}

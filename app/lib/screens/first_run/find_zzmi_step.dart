import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../services/platform_service.dart';
import '../../utils/home_relative.dart';
import '../../utils/notification_actions.dart' show openUrlOrReport;
import '../../utils/notifications.dart';
import '../components/question_parts.dart';
import '../components/settings/settings_widgets.dart';
import '../components/zenith_controls.dart';
import '../shell/keycap.dart' show placeholderSentence;
import 'first_run_flow.dart';
import 'first_run_frame.dart';

/// Where the XXMI Launcher, which installs ZZMI, is downloaded.
const String xxmiLauncherReleases = 'https://github.com/SpectrumQT/XXMI-Launcher/releases/latest';

/// Find ZZMI, the `Onboarding` board: the ZZMI folders found as radio cards, then Choose a different folder
/// (`docs/first-run.md` §3).
class FindZzmiStep extends StatefulWidget {
  const FindZzmiStep({
    super.key,
    required this.model,
    required this.step,
    required this.total,
    required this.platform,
    required this.now,
    required this.onBack,
    required this.onContinue,
  });

  final FindZzmiModel model;
  final int step;
  final int total;
  final PlatformService platform;
  final DateTime Function() now;
  final VoidCallback onBack;
  final VoidCallback onContinue;

  @override
  State<FindZzmiStep> createState() => _FindZzmiStepState();
}

class _FindZzmiStepState extends State<FindZzmiStep> {
  @override
  void initState() {
    super.initState();
    widget.model.search();
  }

  Future<void> _openLauncherPage() =>
      openUrlOrReport(context.loc, context.notify, xxmiLauncherReleases, opener: widget.platform.openUrlInBrowser);

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return ListenableBuilder(
      listenable: widget.model,
      builder: (context, _) {
        final model = widget.model;
        final installs = model.installs;
        final String lead;
        if (installs == null) {
          lead = loc.t('first_run.zzmi.searching');
        } else if (model.foundCount >= 2) {
          lead = loc.plural('first_run.zzmi.found_many', model.foundCount, params: {'count': '${model.foundCount}'});
        } else {
          lead = loc.t(model.foundCount == 1 ? 'first_run.zzmi.found_one' : 'first_run.zzmi.found_none');
        }
        final leadStyle = firstRunLeadStyle(context);
        InlineSpan leadLink(String key, VoidCallback onTap) =>
            linkSpan(loc.t(key), onTap: onTap, style: leadStyle, color: ZenithPalette.of(context).link);
        final now = widget.now();
        return FirstRunPage(
          step: widget.step,
          total: widget.total,
          title: loc.t('first_run.zzmi.title'),
          lead: lead,
          leadSpans: {
            'launcher': leadLink('first_run.zzmi.kind_xxmi', _openLauncherPage),
            'check': leadLink('first_run.zzmi.check_again', model.searchAgain),
          },
          body: [
            if (installs == null)
              FirstRunWorking(loc.t('first_run.zzmi.working'))
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  if (installs.isNotEmpty)
                    ChoiceGroup(
                      label: loc.t('first_run.zzmi.group'),
                      spacing: 10,
                      children: [
                        for (var i = 0; i < installs.length; i++)
                          ZzmiInstallCard(
                            install: installs[i],
                            selected: model.selected == i,
                            recommended: model.recommended == i,
                            home: widget.platform.homeDirectoryPath,
                            now: now,
                            onTap: () => model.select(i),
                          ),
                      ],
                    ),
                  ChooseFolderCard(label: loc.t('first_run.zzmi.choose'), onTap: () => model.chooseFolder(loc.t('settings.paths.zzmi'))),
                  if (model.refusal case final refusal?) OutsideSandboxText(refusal),
                ],
              ),
            const _Note(),
          ],
          footer: FirstRunFooter(
            onBack: widget.onBack,
            onContinue: model.canContinue ? widget.onContinue : null,
          ),
        );
      },
    );
  }
}

/// One ZZMI folder: the kind of install, its path, and what was found in it, ticked on the selected card and in one
/// grey line on the others.
class ZzmiInstallCard extends StatelessWidget {
  const ZzmiInstallCard({
    super.key,
    required this.install,
    required this.selected,
    required this.recommended,
    required this.home,
    required this.now,
    required this.onTap,
  });

  final ZzmiInstall install;
  final bool selected;
  final bool recommended;
  final String? home;
  final DateTime now;
  final VoidCallback onTap;

  static const Map<ZzmiInstallKind, String> _kindKeys = {
    ZzmiInstallKind.xxmiLauncher: 'first_run.zzmi.kind_xxmi',
    ZzmiInstallKind.twintail: 'first_run.zzmi.kind_twintail',
    ZzmiInstallKind.standalone: 'first_run.zzmi.kind_standalone',
    ZzmiInstallKind.chosen: 'first_run.zzmi.kind_chosen',
  };

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final title = loc.t(_kindKeys[install.kind]!);
    final path = homeRelative(install.path, home: home);

    final mods = switch (install.modsFolder) {
      ZzmiModsFolder.hasMods => loc.plural('first_run.zzmi.mods_count', install.modCount, params: {'count': '${install.modCount}'}),
      ZzmiModsFolder.empty => loc.t('first_run.zzmi.mods_empty'),
      ZzmiModsFolder.missing => loc.t('first_run.zzmi.mods_missing'),
    };
    final lastUsed = switch (install.lastUsed) {
      final time? => loc.t(
        install.kind == ZzmiInstallKind.xxmiLauncher ? 'first_run.zzmi.used_by_launcher' : 'first_run.zzmi.last_used',
        params: {'when': whenLabel(loc, time, now)},
      ),
      null => null,
    };
    final noD3dx = install.hasD3dx
        ? null
        : SettingsWarning(loc.t('settings.paths.zzmi_status_missing'), color: palette.needsPick.foreground);

    final Widget facts;
    if (selected) {
      Widget ok(String line) => SettingsOk(line, top: 0, gap: 8, color: palette.textProse);
      facts = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          if (install.hasD3dx) ok(loc.t('first_run.zzmi.d3dx_found')),
          ok(mods),
          if (lastUsed != null) ok(lastUsed),
          ?noD3dx,
        ],
      );
    } else {
      facts = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            [mods, if (lastUsed != null) _lowerFirst(lastUsed)].join(' · '),
            style: text.bodySmall?.copyWith(color: palette.text3),
          ),
          ?noD3dx,
        ],
      );
    }

    return FirstRunOption(
      selected: selected,
      onTap: onTap,
      semanticsLabel: [
        title,
        if (recommended) loc.t('first_run.recommended'),
        path,
        if (install.hasD3dx) loc.t('first_run.zzmi.d3dx_found') else loc.t('settings.paths.zzmi_status_missing'),
        mods,
        ?lastUsed,
      ].join(', '),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 14,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: ChoiceRadio(selected: selected)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: selected ? 8 : 6,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(title, style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text)),
                    if (recommended) ZenithBadge(label: loc.t('first_run.recommended'), tone: palette.badgeOn),
                  ],
                ),
                Text(path, style: ZenithType.of(context).mono.copyWith(color: palette.text2)),
                facts,
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// A fact that follows another in the grey line, as "Mods folder is empty · last used in March".
  static String _lowerFirst(String line) => line.isEmpty ? line : line[0].toLowerCase() + line.substring(1);
}

/// "Not sure? It's the folder with d3dx.ini and a Mods folder inside…", the two names in mono.
class _Note extends StatelessWidget {
  const _Note();

  @override
  Widget build(BuildContext context) {
    final mono = ZenithType.of(context).mono.copyWith(color: ZenithPalette.of(context).text3);
    final spans = placeholderSentence(context.loc.t('first_run.zzmi.note'), {
      'd3dx': TextSpan(text: 'd3dx.ini', style: mono),
      'mods': TextSpan(text: 'Mods', style: mono),
    });
    return Text.rich(TextSpan(children: spans), style: firstRunNoteStyle(context));
  }
}

import 'package:material_ui/material_ui.dart';

import '../../core/button_feedback.dart';
import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../services/platform_service.dart';
import '../../services/wine_prefixes.dart';
import '../../utils/home_relative.dart';
import '../../utils/notifications.dart';
import '../components/question_parts.dart';
import '../components/settings/settings_widgets.dart';
import '../components/zenith_controls.dart';
import '../components/zenith_switch.dart';
import 'first_run_flow.dart';
import 'first_run_frame.dart';

/// Where each recommended family's builds are released, for the No Proton found card's links.
const Map<ProtonFamily, String> protonReleases = {
  ProtonFamily.protonGe: 'https://github.com/GloriousEggroll/proton-ge-custom/releases',
  ProtonFamily.protonCachy: 'https://github.com/CachyOS/proton-cachyos/releases',
  ProtonFamily.dwProton: 'https://dawn.wine/dawn-winery/dwproton/releases',
};

const Map<ProtonFamily, String> _familyKeys = {
  ProtonFamily.protonGe: 'first_run.launch.family_ge',
  ProtonFamily.protonCachy: 'first_run.launch.family_cachy',
  ProtonFamily.dwProton: 'first_run.launch.family_dw',
};

const Map<WineRunnerSource, String> _sourceKeys = {
  WineRunnerSource.steam: 'first_run.launch.source_steam',
  WineRunnerSource.heroic: 'first_run.launch.source_heroic',
  WineRunnerSource.lutris: 'first_run.launch.source_lutris',
  WineRunnerSource.bottles: 'first_run.launch.source_bottles',
  WineRunnerSource.system: 'first_run.launch.source_system',
};

/// Set up launching, Linux only, the `OnboardingLaunch` board: the launcher, the Proton build, umu-launcher, the Wine
/// prefix and the arguments, filled in from what was found (`docs/first-run.md` §4).
class LaunchStep extends StatefulWidget {
  const LaunchStep({
    super.key,
    required this.model,
    required this.zzmi,
    required this.step,
    required this.total,
    required this.platform,
    required this.now,
    required this.onBack,
    required this.onSkip,
    required this.onContinue,
  });

  final LaunchModel model;

  /// The ZZMI folder Find ZZMI chose, which the launcher and the prefix are looked for from.
  final String zzmi;
  final int step;
  final int total;
  final PlatformService platform;
  final DateTime Function() now;
  final VoidCallback onBack;
  final VoidCallback onSkip;
  final VoidCallback onContinue;

  @override
  State<LaunchStep> createState() => _LaunchStepState();
}

class _LaunchStepState extends State<LaunchStep> {
  @override
  void initState() {
    super.initState();
    widget.model.openFor(widget.zzmi);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return ListenableBuilder(
      listenable: widget.model,
      builder: (context, _) {
        final model = widget.model;
        return FirstRunPage(
          step: widget.step,
          total: widget.total,
          compact: true,
          title: loc.t('first_run.launch.title'),
          lead: loc.t('first_run.launch.lead'),
          body: [
            _Labelled(label: loc.t('first_run.launch.launcher_label'), child: _LauncherCard(model: model, home: _home)),
            _Labelled(
              label: loc.t('first_run.launch.proton_label'),
              child: _ProtonPart(model: model, platform: widget.platform),
            ),
            _UmuCard(model: model),
            _Labelled(
              label: loc.t('first_run.launch.prefix_label'),
              child: _PrefixCard(model: model, home: _home, now: widget.now),
            ),
            _Arguments(model: model),
          ],
          footer: FirstRunFooter(
            onBack: widget.onBack,
            skip: TextButton(
              style: firstRunButtonStyle(),
              onPressed: widget.onSkip,
              child: Text(loc.t('first_run.launch.skip')),
            ),
            onContinue: model.canContinue ? widget.onContinue : null,
          ),
        );
      },
    );
  }

  String? get _home => widget.platform.homeDirectoryPath;
}

/// A row's caps label over its card (the board's `.lbl`).
class _Labelled extends StatelessWidget {
  const _Labelled({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Text(
          label.toUpperCase(),
          style: ZenithType.of(context).caps.copyWith(color: ZenithPalette.of(context).text3),
        ),
        child,
      ],
    );
  }
}

/// The board's `.card`: 12px by 14px inside, [content] beside [trailing].
class _Card extends StatelessWidget {
  const _Card({required this.content, this.trailing, this.trailingAtTop = false});

  final Widget content;
  final Widget? trailing;
  final bool trailingAtTop;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.line),
      ),
      child: Row(
        crossAxisAlignment: trailingAtTop ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        spacing: 14,
        children: [Expanded(child: content), ?trailing],
      ),
    );
  }
}

Widget _path(BuildContext context, String path, String? home) => Text(
  homeRelative(path, home: home),
  style: ZenithType.of(context).mono.copyWith(color: ZenithPalette.of(context).text),
);

/// An amber line in the board's warning amber, which is a shade lighter than Settings'.
Widget _warning(BuildContext context, String text) =>
    SettingsWarning(text, color: ZenithPalette.of(context).needsPick.foreground);

Widget _found(BuildContext context, String text) =>
    SettingsOk(text, top: 0, color: ZenithPalette.of(context).textProse);

Widget _change(BuildContext context, VoidCallback onPressed) => OutlinedButton(
  style: smallButtonStyle(context),
  onPressed: onPressed,
  child: Text(context.loc.t('first_run.launch.change')),
);

class _LauncherCard extends StatelessWidget {
  const _LauncherCard({required this.model, required this.home});

  final LaunchModel model;
  final String? home;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final launcher = model.launcher;
    return _Card(
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          if (launcher != null) _path(context, launcher, home),
          if (model.launcherPicked == null && model.launcherBeside != null)
            _found(context, loc.t('first_run.launch.launcher_found')),
          if (launcher == null && model.launcherRead) _warning(context, loc.t('first_run.launch.launcher_missing')),
        ],
      ),
      trailing: _change(context, () => model.pickLauncher(context)),
    );
  }
}

class _ProtonPart extends StatelessWidget {
  const _ProtonPart({required this.model, required this.platform});

  final LaunchModel model;
  final PlatformService platform;

  Future<void> _chooseFolder(BuildContext context) async {
    final loc = context.loc;
    final notify = context.notify;
    final refused = await model.chooseProtonFolder(context.loc.t('first_run.launch.choose_proton_folder'));
    if (refused != null) notify.error(loc.t('first_run.launch.not_proton_title'), body: refused);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final choices = model.choices;
    if (choices == null) return FirstRunWorking(loc.t('first_run.launch.proton_searching'));
    final shown = model.shownProtons;
    if (shown.isEmpty) {
      return NoProtonCard(
        platform: platform,
        onCheckAgain: model.scanProtons,
        onChooseFolder: () => _chooseFolder(context),
      );
    }
    ProtonRow row(WineRunner build, {bool grouped = false}) => ProtonRow(
      key: ValueKey(build.path),
      runner: build,
      picked: model.isPicked(build),
      recommended: build == choices.recommended,
      grouped: grouped,
      selected: model.runner == build.path,
      onTap: () => model.selectRunner(build.path),
    );
    final rows = [
      for (final build in shown) row(build),
      if (model.hiddenProtons > 0) _OthersRow(key: const ValueKey('others'), model: model),
      if (model.othersOpen)
        for (final (family, builds) in choices.others) ...[
          _FamilyHeading(loc.t(family != null ? _familyKeys[family]! : 'first_run.launch.family_other')),
          for (final build in builds) row(build, grouped: true),
        ],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: palette.card,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.line),
          ),
          child: ChoiceGroup(
            label: loc.t('first_run.launch.proton_label'),
            spacing: 0,
            children: [
              for (final (i, row) in rows.indexed) ...[
                if (i > 0) Divider(height: 1, thickness: 1, color: palette.divider),
                row,
              ],
            ],
          ),
        ),
        ZenithLink(
          loc.t('first_run.launch.choose_proton'),
          onTap: () => _chooseFolder(context),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: palette.link,
            decoration: TextDecoration.underline,
            decorationColor: palette.link,
          ),
        ),
      ],
    );
  }
}

/// Folds the older and other builds out, and away again. Its arrow stands where the rows have their radio.
class _OthersRow extends StatelessWidget {
  const _OthersRow({super.key, required this.model});

  final LaunchModel model;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final open = model.othersOpen;
    final count = model.hiddenProtons;
    return Semantics(
      button: true,
      expanded: open,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: model.toggleOthers,
          hoverColor: palette.rowHover,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              spacing: 12,
              children: [
                SizedBox(
                  width: 18,
                  child: Icon(
                    open ? Icons.expand_more_rounded : Icons.chevron_right_rounded,
                    size: 18,
                    color: palette.text2,
                  ),
                ),
                Expanded(
                  child: Text(
                    open
                        ? loc.t('first_run.launch.others_hide')
                        : loc.plural('first_run.launch.others_show', count, params: {'count': '$count'}),
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(color: palette.text2),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A family's name over its older builds.
class _FamilyHeading extends StatelessWidget {
  const _FamilyHeading(this.name);

  final String name;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Container(
      color: ZenithPalette.of(context).dialog,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
      child: CapsLabel(name),
    ),
  );
}

/// One Proton build: its folder name in mono with its release under it when the name doesn't tell, Recommended when
/// it is, and on the right its family, or where it came from when that is known already.
///
/// Not `ChoiceRowFrame`: that draws each row as a card of its own, where the board's builds are rows of one card
/// split by hairlines.
class ProtonRow extends StatelessWidget {
  const ProtonRow({
    super.key,
    required this.runner,
    required this.picked,
    required this.recommended,
    required this.grouped,
    required this.selected,
    required this.onTap,
  });

  final WineRunner runner;

  /// Whether the user picked its folder with Choose a Proton folder instead.
  final bool picked;
  final bool recommended;

  /// Whether the row is under its family's heading.
  final bool grouped;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final family = grouped ? null : runner.family;
    final release = runner.releaseNotInName;
    final mono = ZenithType.of(context).mono;
    final where = picked
        ? loc.t('first_run.launch.source_chosen')
        : loc.t(family != null ? _familyKeys[family]! : _sourceKeys[runner.source]!);
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      label: [runner.name, ?release, if (recommended) loc.t('first_run.recommended'), where].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected ? palette.rowPicked : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          hoverColor: palette.rowHover,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              spacing: 12,
              children: [
                ChoiceRadio(selected: selected),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(runner.name, style: mono.copyWith(fontWeight: FontWeight.w600, color: palette.text)),
                          if (recommended)
                            ZenithBadge(label: loc.t('first_run.recommended'), tone: palette.badgeOn),
                        ],
                      ),
                      if (release != null) Text(release, style: mono.copyWith(color: palette.text3)),
                    ],
                  ),
                ),
                Text(where, style: firstRunNoteStyle(context)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The board's amber card for no Proton found: where to get a recommended build, Check again, and a folder to pick.
class NoProtonCard extends StatelessWidget {
  const NoProtonCard({super.key, required this.platform, required this.onCheckAgain, required this.onChooseFolder});

  final PlatformService platform;
  final VoidCallback onCheckAgain;
  final VoidCallback onChooseFolder;

  Future<void> _open(BuildContext context, String url) async {
    final loc = context.loc;
    final notify = context.notify;
    if (!await platform.openUrlInBrowser(url)) notify.error(loc.t('about.links.open_failed'), body: url);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final warn = palette.needsPick;
    final chip = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(0, 28)),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 11)),
      textStyle: WidgetStatePropertyAll(text.labelMedium),
      backgroundColor: WidgetStatePropertyAll(palette.attentionTile.background),
      foregroundColor: WidgetStatePropertyAll(palette.warnTitle),
      // A foreground of its own brings Material's ink with it; the press feedback is the theme's.
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      side: WidgetStatePropertyAll(BorderSide(color: warn.border!)),
      shape: pressShape(const StadiumBorder()),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: warn.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: warn.border!),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.warning_amber_rounded, size: 16, color: warn.foreground),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Text(
                  loc.t('first_run.launch.no_proton_title'),
                  style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.warnTitle),
                ),
                Text(
                  loc.t('first_run.launch.no_proton_body'),
                  style: text.bodyMedium?.copyWith(color: palette.attention.foreground),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final MapEntry(key: family, value: url) in protonReleases.entries)
                      OutlinedButton(
                        style: chip,
                        onPressed: () => _open(context, url),
                        child: Text(loc.t(_familyKeys[family]!)),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _CheckAgain(onPressed: onCheckAgain),
                      TextButton(
                        style: smallButtonStyle(context),
                        onPressed: onChooseFolder,
                        child: Text(loc.t('first_run.launch.choose_proton_folder')),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CheckAgain extends StatelessWidget {
  const _CheckAgain({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    style: smallButtonStyle(context),
    onPressed: onPressed,
    icon: const Icon(Icons.sync_rounded),
    label: Text(context.loc.t('first_run.launch.check_again')),
  );
}

class _UmuCard extends StatelessWidget {
  const _UmuCard({required this.model});

  final LaunchModel model;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final missing = model.umuRead && !model.umuFound;
    return _Card(
      trailingAtTop: missing,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(loc.t('first_run.launch.umu_title'), style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: palette.text)),
          Text(loc.t('first_run.launch.umu_hint'), style: firstRunNoteStyle(context)),
          if (model.umuFound) _found(context, loc.t('first_run.launch.umu_found')),
          if (missing)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  _warning(context, loc.t('first_run.launch.umu_missing')),
                  Text(loc.t('first_run.launch.umu_direct'), style: text.bodySmall?.copyWith(color: palette.text2)),
                  _CheckAgain(onPressed: model.checkUmu),
                ],
              ),
            ),
        ],
      ),
      trailing: ZenithSwitch(
        value: model.useUmu,
        semanticLabel: loc.t('first_run.launch.umu_title'),
        onChanged: model.umuFound ? model.setUseUmu : null,
      ),
    );
  }
}

class _PrefixCard extends StatelessWidget {
  const _PrefixCard({required this.model, required this.home, required this.now});

  final LaunchModel model;
  final String? home;
  final DateTime Function() now;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final prefix = model.prefix;
    final suggestion = model.suggestion;
    final Widget? note;
    if (model.prefixPicked != null || suggestion == null) {
      note = null;
    } else {
      note = switch (suggestion.reason) {
        PrefixReason.holdsZzmi => Text(loc.t('first_run.launch.prefix_holds_zzmi'), style: firstRunNoteStyle(context)),
        PrefixReason.gameRanHere => Text(
          loc.t('first_run.launch.prefix_game_ran', params: {'when': whenLabel(loc, suggestion.gameLastRan!, now())}),
          style: firstRunNoteStyle(context),
        ),
        PrefixReason.none => _warning(context, loc.t('first_run.launch.prefix_none')),
      };
    }
    // Settings' warnings for the layout, for Proton, which is all this step sets.
    final layoutWarning = switch (model.layout) {
      WinePrefixLayout.missing => 'settings.launch.prefix_missing',
      WinePrefixLayout.plain when !model.useUmu => 'settings.launch.prefix_nested',
      _ => null,
    };
    return _Card(
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          if (prefix != null) _path(context, prefix, home),
          ?note,
          if (layoutWarning != null) _warning(context, loc.t(layoutWarning)),
        ],
      ),
      trailing: _change(context, () => model.pickPrefix(loc.t('settings.launch.prefix_choose'))),
    );
  }
}

/// Launch arguments, folded away under a disclosure as the board draws them.
class _Arguments extends StatelessWidget {
  const _Arguments({required this.model});

  final LaunchModel model;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final open = model.argumentsOpen;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Semantics(
          expanded: open,
          child: TextButton.icon(
            style: const ButtonStyle(
              minimumSize: WidgetStatePropertyAll(Size(0, 28)),
              padding: WidgetStatePropertyAll(EdgeInsets.zero),
            ),
            onPressed: model.toggleArguments,
            icon: Icon(open ? Icons.expand_more_rounded : Icons.chevron_right_rounded),
            label: Text(loc.t('first_run.launch.arguments')),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.only(left: 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                TextField(
                  controller: model.arguments,
                  style: ZenithType.of(context).mono.copyWith(color: palette.text),
                  decoration: InputDecoration(hintText: loc.t('first_run.launch.arguments')),
                ),
                Text(loc.t('first_run.launch.arguments_note'), style: firstRunNoteStyle(context)),
              ],
            ),
          ),
      ],
    );
  }
}

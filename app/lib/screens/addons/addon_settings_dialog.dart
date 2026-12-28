import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../services/addons/addon_catalog.dart';
import '../../services/addons/addon_jobs.dart';
import '../../services/addons/addon_settings.dart';
import '../../utils/addon_providers.dart';
import '../../utils/game_watch.dart' show GameState;
import '../../utils/notification_actions.dart';
import '../../utils/read_listened.dart';
import '../../utils/state_providers.dart';
import '../components/character_tile.dart';
import '../components/zenith_controls.dart';
import '../components/zenith_dialog.dart';
import '../components/zenith_switch.dart';
import '../shell/keycap.dart' show keycapSentence;
import 'addon_clash_dialog.dart' show addonGround;
import 'addon_job_press.dart';
import 'addon_line.dart';

/// Opens the settings window of the addon [id], with what is on disk now. Does nothing while one is open.
///
/// [urlOpener] opens Report on GitHub's link. Injected only by tests.
Future<void> showAddonSettings(
  BuildContext context,
  AddonId id, {
  NotificationUrlOpener? urlOpener,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final open = container.read(addonSettingsOpenProvider.notifier);
  if (open.state != null) return;
  open.state = id;
  // Read first and kept, so no switch is seen moving to where it belongs.
  final settings = container.listen(addonSettingsProvider(id), (_, _) {});
  try {
    try {
      await readListened(container, addonSettingsProvider(id).future);
    } catch (_) {
      // The window says it.
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => AddonSettingsDialog(id: id, urlOpener: urlOpener),
    );
  } finally {
    settings.close();
    open.state = null;
    container.read(noOutlinesTroubleProvider.notifier).state = null;
  }
}

/// The settings of one addon, each saved as soon as its switch is pressed.
///
/// A switch shows what is on disk ([addonSettingsProvider]), so it moves only once the change is there.
/// Closing the window stops nothing, since the jobs run on the app's container.
class AddonSettingsDialog extends ConsumerWidget {
  const AddonSettingsDialog({super.key, required this.id, this.urlOpener});

  final AddonId id;
  final NotificationUrlOpener? urlOpener;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final spec = addonCatalog[id]!;
    final name = {'name': spec.name};
    final read = ref.watch(addonSettingsProvider(id));
    final now = read.value;
    final work = ref.watch(addonWorkProvider.select((work) => work[id]?.kind));
    final canSet = now != null && now.fits && (work == null || work.isSetting);

    return ZenithDialog.sectioned(
      width: 540,
      coverHeader: true,
      closeAlignsStart: false,
      headerPadding: const EdgeInsets.fromLTRB(24, 20, 24, 14),
      leading: GroundTile(
        ground: addonGround(palette, id),
        width: 56,
        height: 40,
        radius: 8,
        bordered: true,
      ),
      title: loc.t('addons.settings_label', params: name),
      subtitle: loc.t('addons.by', params: {'author': spec.author}),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          if (read.hasError)
            AddonLine(AddonLineTone.red, loc.t('addons.why.file'))
          else if (now != null && !now.fits)
            AddonLine(
              AddonLineTone.amber,
              loc.t('addons.set.too_old', params: name),
            ),
          ...switch (id) {
            AddonId.rabbitFx => _rabbitFx(context, ref, now, canSet: canSet),
            AddonId.censorRemover => [
              _noOutlines(context, ref, now, canSet: canSet),
            ],
            AddonId.hideUid ||
            AddonId.agentViewer ||
            AddonId.universalHideUi => const <Widget>[],
          },
        ],
      ),
      footerStart: canSet
          // Leaves the button its place beside the text.
          ? ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Text(
                loc.t(
                  id == AddonId.censorRemover
                      ? 'addons.set.censor_remover_applies'
                      : 'addons.set.applies',
                ),
                style: text.bodySmall?.copyWith(color: palette.text3),
              ),
            )
          : null,
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(loc.t('addons.set.done')),
        ),
      ],
    );
  }

  List<Widget> _rabbitFx(
    BuildContext context,
    WidgetRef ref,
    AddonSettingsNow? now, {
    required bool canSet,
  }) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final small = Theme.of(context).textTheme.bodySmall;
    final running = ref.watch(gameWatchProvider) == GameState.running;
    final cached = now?.settings.shaderCache ?? false;
    final press = AddonJobPress.of(context);
    return [
      _Setting(
        label: loc.t('addons.set.shader_cache'),
        value: cached,
        onChanged: canSet
            ? (on) => unawaited(press.setRabbitFx(setShaderCache, on: on))
            : null,
        lines: [
          _About([TextSpan(text: loc.t('addons.set.shader_cache_about'))]),
          if (canSet)
            _About([
              TextSpan(text: loc.t('addons.set.shader_cache_by_zenith')),
            ], strong: true),
        ],
      ),
      if (canSet && !cached)
        Text(
          loc.t('addons.set.shader_cache_off'),
          style: small?.copyWith(color: palette.attentionTile.foreground),
        ),
      _Setting(
        label: loc.t('addons.set.remove_censoring'),
        value: now?.removesCensoring ?? false,
        onChanged: canSet && !running
            ? (on) => unawaited(press.setRabbitFx(setRemoveCensoring, on: on))
            : null,
        lines: [
          _About([
            TextSpan(text: loc.t('addons.set.remove_censoring_about')),
            if (canSet && !running) ...[
              const TextSpan(text: ' '),
              ...keycapSentence(
                context,
                loc.t('addons.set.remove_censoring_key'),
                removeCensoringKey,
              ),
            ],
          ]),
          if (canSet && running)
            _About(
              keycapSentence(
                context,
                loc.t('addons.set.game_running'),
                removeCensoringKey,
              ),
              strong: true,
            ),
        ],
      ),
    ];
  }

  Widget _noOutlines(
    BuildContext context,
    WidgetRef ref,
    AddonSettingsNow? now, {
    required bool canSet,
  }) {
    final loc = context.loc;
    final on = now?.settings.noOutlines ?? false;
    // Until the file is there, which is before the job ends.
    final downloading =
        !on &&
        ref.watch(
          addonWorkProvider.select(
            (work) => work[id]?.kind == AddonWorkKind.turningOn,
          ),
        );
    final trouble = on || downloading
        ? null
        : ref.watch(noOutlinesTroubleProvider);
    final press = AddonJobPress.of(context, urlOpener: urlOpener);
    void set(bool on) => unawaited(press.setOutlinesGone(on: on));
    // Read out by a screen reader, since it changes while the focus is elsewhere.
    Widget said(Widget child) => Semantics(liveRegion: true, child: child);
    Widget button(Widget child) =>
        Padding(padding: const EdgeInsets.only(top: 5), child: child);

    return _Setting(
      label: loc.t('addons.set.no_outlines'),
      value: on,
      onChanged: canSet && !downloading && trouble is! AddonRefused
          ? set
          : null,
      lines: [
        _About(
          keycapSentence(context, loc.t('addons.set.no_outlines_about'), '9'),
        ),
        if (downloading)
          said(
            _About([
              TextSpan(text: loc.t('addons.set.no_outlines_downloading')),
            ], strong: true),
          )
        else
          ...switch (trouble) {
            _ when !canSet => const [],
            null when on => const [],
            null => [
              _About([
                TextSpan(text: loc.t('addons.set.no_outlines_download')),
              ], strong: true),
            ],
            AddonNotDownloaded() => [
              said(
                AddonLine(
                  AddonLineTone.red,
                  loc.t('addons.set.no_outlines_not_downloaded'),
                ),
              ),
              button(
                OutlinedButton.icon(
                  style: smallButtonStyle(context),
                  onPressed: () => set(true),
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(loc.t('notifications.actions.retry')),
                ),
              ),
            ],
            AddonRefused() => [
              said(
                AddonLine(
                  AddonLineTone.amber,
                  loc.t('addons.set.no_outlines_not_supported'),
                ),
              ),
              button(
                OutlinedButton(
                  style: smallButtonStyle(context),
                  onPressed: () => unawaited(press.reportNoOutlines(trouble)),
                  child: Text(loc.t('addons.report')),
                ),
              ),
            ],
          },
      ],
    );
  }
}

/// One setting: its name, what it does and how it stands, and its switch.
class _Setting extends StatelessWidget {
  const _Setting({
    required this.label,
    required this.lines,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final List<Widget> lines;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.outline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Text(
                  label,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: palette.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                ...lines,
              ],
            ),
          ),
          ZenithSwitch(
            value: value,
            semanticLabel: label,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

/// A sentence under a setting's name. [strong] is for how it stands now.
class _About extends StatelessWidget {
  const _About(this.spans, {this.strong = false});

  final List<InlineSpan> spans;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    return Text.rich(
      TextSpan(children: spans),
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: strong ? palette.text2 : palette.text3,
        height: 1.55,
      ),
    );
  }
}

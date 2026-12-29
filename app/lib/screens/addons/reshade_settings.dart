import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../services/addons/reshade/reshade_files.dart';
import '../../services/addons/reshade/reshade_ini.dart';
import '../../services/key_combo.dart' show keyCaps;
import '../../services/platform_service_factory.dart';
import '../../utils/addon_providers.dart';
import '../../utils/game_watch.dart' show GameState;
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../components/key_combo_button.dart';
import '../components/zenith_controls.dart';
import 'addon_job_press.dart';
import 'addon_setting_parts.dart';
import 'reshade_warning_dialog.dart';

/// ReShade's settings, in its settings window.
class ReShadeSettings extends ConsumerWidget {
  const ReShadeSettings({
    super.key,
    required this.now,
    required this.canSet,
    this.urlOpener,
    this.folderOpener,
  });

  /// What is on disk, null when it can't be read.
  final ReShadeState? now;

  /// Whether the controls can be used.
  final bool canSet;

  /// Opens Report on GitHub's link. Injected only by tests.
  final NotificationUrlOpener? urlOpener;

  /// Opens a folder in the file manager. Injected only by tests.
  final NotificationFolderOpener? folderOpener;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final running = ref.watch(gameWatchProvider) == GameState.running;
    final folder = reShadeFolder(ref.watch(zzmiPathProvider)).path;
    final downloading = ref.watch(
      addonWorkProvider.select(
        (work) => work[AddonId.reShade]?.kind == AddonWorkKind.downloading,
      ),
    );
    final press = AddonJobPress.of(context, urlOpener: urlOpener);
    void keepOffUi(bool on) => unawaited(press.keepFiltersOffUi(on: on));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: addonSettingGap,
      children: [
        _MenuKeySetting(
          combo: (now ?? const ReShadeState()).menuCombo,
          running: canSet && running,
          onChanged: canSet && !running && !downloading
              ? (combo) => unawaited(press.setMenuKey(combo))
              : null,
        ),
        DownloadedSetting(
          label: loc.t('addons.set.filters_off_ui'),
          about: SettingAbout([
            TextSpan(text: loc.t('addons.set.filters_off_ui_about')),
          ]),
          value: now?.uiKept ?? false,
          canSet: canSet && !running,
          downloading: downloading,
          note: canSet && running ? loc.t('addons.set.close_game') : null,
          onChanged: (on) async {
            if (on && !await askReShadeAddonBuild(context)) return;
            keepOffUi(on);
          },
          // The warning was read before the first try.
          onRetry: () => keepOffUi(true),
          onReport: (refused) => unawaited(press.reportUiList(refused)),
        ),
        _FolderSetting(
          label: loc.t('addons.set.filters'),
          about: loc.t('addons.set.filters_about'),
          openLabel: loc.t('addons.set.filters_open'),
          folder: p.join(folder, 'reshade-shaders'),
          opener: folderOpener,
        ),
        _FolderSetting(
          label: loc.t('addons.set.presets'),
          about: loc.t('addons.set.presets_about'),
          openLabel: loc.t('addons.set.presets_open'),
          folder: p.join(folder, 'Presets'),
          opener: folderOpener,
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: palette.ground,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              Text(
                loc.t('addons.set.reshade_files'),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: palette.text2),
              ),
              Text(
                'ZZMI/ReShade',
                style: ZenithType.of(context).monoSmall
                    .copyWith(color: palette.textProse, height: 1.5),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The key that opens ReShade's menu, and the button that records another.
class _MenuKeySetting extends StatefulWidget {
  const _MenuKeySetting({
    required this.combo,
    required this.running,
    required this.onChanged,
  });

  final String combo;

  /// Whether the game keeps it from being changed.
  final bool running;

  /// Null while it can't be changed.
  final ValueChanged<String>? onChanged;

  @override
  State<_MenuKeySetting> createState() => _MenuKeySettingState();
}

class _MenuKeySettingState extends State<_MenuKeySetting> {
  bool _recording = false;

  void _record(bool recording) => setState(() => _recording = recording);

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return _SettingRow(
      label: loc.t('addons.set.menu_key'),
      lines: [
        SettingAbout([TextSpan(text: loc.t('addons.set.menu_key_about'))]),
        if (widget.running)
          SettingAbout([
            TextSpan(text: loc.t('addons.set.close_game')),
          ], strong: true),
      ],
      control: SizedBox(
        width: 160,
        child: KeyComboButton(
          combo: widget.combo,
          semanticLabel: _recording
              ? loc.t('addons.set.menu_key_recording')
              : loc.t(
                  'addons.set.menu_key_label',
                  params: {'keys': keyCaps(widget.combo, loc.t).join(' ')},
                ),
          recording: _recording,
          accepts: (combo) => reShadeKeyOf(combo) != null,
          onStart: widget.onChanged == null ? null : () => _record(true),
          onCancel: () => _record(false),
          onRecorded: (combo) {
            _record(false);
            widget.onChanged?.call(combo);
          },
        ),
      ),
    );
  }
}

/// A folder of ReShade's that the player puts files in, and the button that opens it.
class _FolderSetting extends StatelessWidget {
  const _FolderSetting({
    required this.label,
    required this.about,
    required this.openLabel,
    required this.folder,
    required this.opener,
  });

  final String label;
  final String about;

  /// The button's name for a screen reader.
  final String openLabel;
  final String folder;
  final NotificationFolderOpener? opener;

  /// A folder that is gone counts as one that can't be opened, whatever the file manager makes of it.
  Future<bool> _open(String folder) async =>
      await Directory(folder).exists() &&
      await (opener ??
          PlatformServiceFactory.getInstance().openFolderInFileManager)(folder);

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    void open() => unawaited(
      openFolderOrReport(loc, context.notify, folder, opener: _open),
    );
    return _SettingRow(
      label: label,
      lines: [
        SettingAbout([TextSpan(text: about)]),
      ],
      control: Semantics(
        button: true,
        label: openLabel,
        excludeSemantics: true,
        onTap: open,
        child: OutlinedButton.icon(
          style: smallButtonStyle(context),
          onPressed: open,
          icon: const Icon(Icons.folder_outlined),
          label: Text(loc.t('notifications.actions.open_folder')),
        ),
      ),
    );
  }
}

/// A setting whose [control] is a button, in the middle beside its text.
class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.label,
    required this.lines,
    required this.control,
  });

  final String label;
  final List<Widget> lines;
  final Widget control;

  @override
  Widget build(BuildContext context) => SettingCard(
    child: Row(
      spacing: 16,
      children: [
        Expanded(
          child: SettingText(label: label, lines: lines),
        ),
        control,
      ],
    ),
  );
}

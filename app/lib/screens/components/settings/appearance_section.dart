import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/palette.dart';
import '../../../l10n/app_localizations.dart';
import '../../../services/api_service.dart';
import '../../../utils/notification_actions.dart';
import '../../../utils/notifications.dart';
import '../../../utils/state_providers.dart';
import '../colour_picker.dart';
import '../swatch_button.dart';
import '../zenith_controls.dart';
import '../zenith_menu.dart';
import 'settings_widgets.dart';

/// Persists the theme choice. Production is [ApiService.setThemeMode].
///
/// The writers are seams: a test that pressed a choice must not write the developer's real `config.json`.
typedef ThemeModeWriter = Future<void> Function(ThemeMode mode);

/// Persists the accent choice. Production is [ApiService.setAccent].
typedef AccentWriter = Future<void> Function(Accent accent);

/// Persists the language. Production is [ApiService.setLanguage].
typedef LanguageWriter = Future<void> Function(String languageCode);

/// Settings' **Appearance** section: the theme, the accent and the language.
///
/// Dark, light or system. System is not "dark off": it defers to the desktop, which is the only choice that stays
/// right when the desktop changes on a schedule. Each choice goes to its provider first so the app repaints this
/// frame, then to disk so it survives a restart.
class AppearanceSection extends ConsumerWidget {
  const AppearanceSection({super.key, this.writer, this.accentWriter, this.languageWriter});

  final ThemeModeWriter? writer;
  final AccentWriter? accentWriter;
  final LanguageWriter? languageWriter;

  static const _themes = [ThemeMode.dark, ThemeMode.light, ThemeMode.system];
  static const _languages = ['en', 'uk'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final locale = ref.watch(localeProvider).languageCode;

    return SettingsSectionBlock(
      title: loc.t('settings.nav.appearance'),
      children: [
        SettingsRow(
          label: loc.t('settings.appearance.theme'),
          description: null,
          trailing: ZenithSegments<ThemeMode>(
            value: ref.watch(themeModeProvider),
            options: [for (final mode in _themes) (mode, loc.t('settings.appearance.theme_${mode.name}'))],
            onChanged: (mode) {
              ref.read(themeModeProvider.notifier).state = mode;
              (writer ?? ApiService.setThemeMode)(mode);
            },
          ),
        ),
        SettingsRow(
          label: loc.t('settings.appearance.accent'),
          description: null,
          trailing: _AccentPicker(writer: accentWriter ?? ApiService.setAccent),
        ),
        SettingsRow(
          label: loc.t('settings.language.label'),
          description: null,
          trailing: SettingsSelect<String>(
            value: _languages.contains(locale) ? locale : 'en',
            semanticLabel: loc.t('settings.language.label'),
            options: [for (final code in _languages) (code, loc.t('language_names.$code'))],
            onChanged: (code) => _changeLanguage(context, ref, code),
          ),
        ),
      ],
    );
  }

  Future<void> _changeLanguage(BuildContext context, WidgetRef ref, String code) async {
    if (code == ref.read(localeProvider).languageCode) return;
    final notify = context.notify;
    final loc = context.loc;
    ref.read(localeProvider.notifier).state = Locale(code);
    try {
      await (languageWriter ?? ApiService.setLanguage)(code);
    } catch (e) {
      final title = loc.t('settings.language.error_title');
      notify.error(title, body: '$e', actions: [copyDetailsAction(loc, notify, title: title, body: '$e')]);
    }
  }
}

/// One swatch per accent, each painted in the colour it gives the current theme, and one for the user's own colour.
/// Paper's colour is its primary button, since its accent stays violet.
class _AccentPicker extends ConsumerStatefulWidget {
  const _AccentPicker({required this.writer});

  final AccentWriter writer;

  @override
  ConsumerState<_AccentPicker> createState() => _AccentPickerState();
}

class _AccentPickerState extends ConsumerState<_AccentPicker> {
  /// Saves the user's own colour once it rests: dragging changes it many times a second.
  Timer? _saving;
  OwnAccent? _unsaved;

  @override
  void dispose() {
    _save();
    super.dispose();
  }

  void _save() {
    _saving?.cancel();
    if (_unsaved case final own?) widget.writer(own);
    _unsaved = null;
  }

  void _pick(Accent accent) {
    _save();
    ref.read(accentProvider.notifier).state = accent;
    widget.writer(accent);
  }

  void _pickOwn(int rgb) {
    // The popover is a page of its own, so it can still report a change once this one is gone.
    if (!mounted) return;
    final own = OwnAccent(rgb);
    ref.read(accentProvider.notifier).state = own;
    ref.read(ownAccentProvider.notifier).state = own;
    _unsaved = own;
    _saving?.cancel();
    _saving = Timer(const Duration(milliseconds: 300), _save);
  }

  /// Opens the picker over the tile that [context] is, on the user's own colour or else on the one that is on.
  Future<void> _openPicker(BuildContext context) async {
    final own = ref.read(ownAccentProvider);
    final on = ref.read(accentProvider);
    final initial = own?.rgb ?? _shown(ZenithPalette.of(context).brightness, on).toARGB32() & 0xFFFFFF;
    if (own != null && on != own) _pick(own);
    final tile = context.findRenderObject()! as RenderBox;
    final box = tile.localToGlobal(Offset.zero) & tile.size;
    await showZenithPopover<void>(
      context,
      // Its right edge lines up with the tile's, 6px past it.
      target: Rect.fromLTRB(box.right + 6 - ColourPicker.width, box.top, box.right + 6, box.bottom),
      gap: 12,
      builder: (context) => ColourPicker(
        label: context.loc.t('settings.appearance.accent_own'),
        initial: initial,
        onChanged: _pickOwn,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final selected = ref.watch(accentProvider);
    final own = ref.watch(ownAccentProvider);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        for (final accent in AccentChoice.values)
          SwatchButton(
            label: loc.t('settings.appearance.accent_${accent.name}'),
            color: _shown(palette.brightness, accent),
            selected: accent == selected,
            onTap: () => _pick(accent),
          ),
        Builder(
          builder: (context) => SwatchButton(
            label: loc.t('settings.appearance.accent_own'),
            color: palette.field,
            gradient: const SweepGradient(
              colors: ZenithPalette.ownAccentTile,
              // A sweep starts at the right.
              transform: GradientRotation(-math.pi / 2),
            ),
            selected: selected is OwnAccent,
            onTap: () => _openPicker(context),
            child: own == null
                ? null
                : Container(
                    margin: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: own.color,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: palette.field, width: 2),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  static Color _shown(Brightness brightness, Accent accent) {
    final palette = ZenithPalette.forBrightness(brightness, accent);
    return accent == AccentChoice.paper ? palette.primary : palette.accent;
  }
}

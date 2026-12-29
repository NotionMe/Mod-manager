import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../models/gamebanana/gb_file.dart';
import '../../models/gamebanana/gb_mod.dart';
import '../../services/addons/addon_catalog.dart';
import '../../services/addons/addon_copies.dart';
import '../../services/addons/addon_versions.dart';
import '../../services/addons/reshade/reshade_files.dart' show reShadeFolder;
import '../../services/gamebanana/content_filter.dart';
import '../../services/key_combo.dart' show keyCaps;
import '../../utils/addon_providers.dart';
import '../../utils/marketplace_providers.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../components/marketplace/gb_thumbnail.dart';
import '../components/progress_track.dart';
import '../components/zenith_controls.dart';
import '../components/zenith_menu.dart';
import '../components/zenith_switch.dart';
import 'addon_clash_dialog.dart' show addonGround;
import 'addon_job_press.dart';
import 'addon_line.dart';
import 'addon_settings_dialog.dart';

/// One addon on the Addons page: its picture, what it does, and the one or two things the user can do with it now.
///
/// While a job runs it shows only that, since none of the rest applies until the job ends.
/// Turning on a setting that has to be downloaded leaves the switch and the gear, whose window shows more of it.
/// Any other change of a setting doesn't show on the card.
class AddonCard extends ConsumerWidget {
  const AddonCard({super.key, required this.id, this.urlOpener});

  static const gearKey = ValueKey('addon-settings');
  static const moreKey = ValueKey('addon-more');

  final AddonId id;

  /// Opens Report on GitHub's link. Injected only by tests.
  final NotificationUrlOpener? urlOpener;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final (:name, :author) = addonTitle(id);
    final state = _CardState.watch(ref, id);
    final menuKey = id == AddonId.reShade
        ? ref.watch(
            reShadeProvider.select(
              (read) =>
                  keyCaps((read.value ?? const ReShadeState()).menuCombo, loc.t)
                      .join(' '),
            ),
          )
        : '';

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: name,
      // Tab goes through one card before the next, not along the row of cards.
      child: FocusTraversalGroup(
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: palette.card,
            borderRadius: BorderRadius.circular(14),
          ),
          // Over the picture, whose corners would cover it.
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: palette.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Banner(id: id),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        spacing: 12,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name,
                                  style: text.titleSmall?.copyWith(
                                    color: palette.text,
                                  ),
                                ),
                                Text(
                                  loc.t(
                                    'addons.by',
                                    params: {'author': author},
                                  ),
                                  style: text.bodySmall?.copyWith(
                                    color: palette.text3,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          ?_mainControl(context, state),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        loc.t(
                          switch (id) {
                            AddonId.rabbitFx => 'addons.rabbitfx_description',
                            AddonId.censorRemover =>
                              'addons.censor_remover_description',
                            AddonId.hideUid => 'addons.hideuid_description',
                            AddonId.agentViewer =>
                              'addons.agent_viewer_description',
                            AddonId.universalHideUi =>
                              'addons.universal_hide_ui_description',
                            AddonId.reShade when menuKey.isEmpty =>
                              'addons.reshade_description_no_key',
                            AddonId.reShade => 'addons.reshade_description',
                          },
                          params: {'key': menuKey},
                        ),
                        style: text.bodySmall?.copyWith(
                          color: palette.text2,
                          height: 1.55,
                        ),
                      ),
                      if (_line(context, state) case final line?) ...[
                        const SizedBox(height: 10),
                        line,
                      ],
                      const SizedBox(height: 10),
                      const Spacer(),
                      ?_foot(context, state),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The switch or button at the end of the name's row. None while a job runs or the library is still being read.
  Widget? _mainControl(BuildContext context, _CardState state) {
    final loc = context.loc;
    final name = addonTitle(id).name;
    AddonJobPress press() => AddonJobPress.of(context);
    Widget install(String label, IconData icon, {bool on = true}) =>
        OutlinedButton.icon(
          style: smallButtonStyle(context),
          onPressed: on ? () => unawaited(press().install(id)) : null,
          icon: Icon(icon),
          label: Text(label),
        );

    return switch (state) {
      _Unread() || _Unreadable() || _Working() => null,
      _Installed(on: final isOn, :final downloading) => ZenithSwitch(
        value: isOn,
        semanticLabel: loc.t(
          isOn ? 'addons.turn_off' : 'addons.turn_on',
          params: {'name': name},
        ),
        // A press on ReShade's doesn't wait for the download, as `addonSwitchIsLive` says.
        onChanged: downloading != null && id == AddonId.reShade
            ? null
            : (on) => unawaited(press().turn(id, on: on, askOver: context)),
      ),
      _Copied(:final copy, :final foldersSet) => OutlinedButton(
        style: smallButtonStyle(context),
        onPressed: foldersSet ? () => unawaited(press().move([copy])) : null,
        child: Text(loc.t('addons.move')),
      ),
      _NotInstalled(:final notDownloaded, :final foldersSet, :final refused) =>
        notDownloaded
            ? install(
                loc.t('notifications.actions.retry'),
                Icons.refresh_rounded,
                on: foldersSet,
              )
            : install(
                loc.t('addons.install'),
                Icons.download_rounded,
                on: foldersSet && refused == null,
              ),
    };
  }

  /// The one line under the description: the first of these that applies.
  Widget? _line(BuildContext context, _CardState state) {
    final loc = context.loc;
    final container = ProviderScope.containerOf(context, listen: false);
    final name = addonTitle(id).name;

    Widget noFolders() => AddonLine(
      AddonLineTone.calm,
      loc.t('addons.no_folders'),
      link: loc.t('notifications.actions.open_settings'),
      onLink: () => openSettings(container),
    );
    Widget unsupported(_Refusal refused, {required bool installed}) =>
        AddonLine(
          AddonLineTone.amber,
          loc.t(
            switch ((refused.noOutlines, installed)) {
              (false, true) when id == AddonId.reShade =>
                'addons.unsupported_ui_list',
              (false, true) => 'addons.unsupported',
              (false, false) => 'addons.unsupported_install',
              (true, true) => 'addons.unsupported_outlines',
              (true, false) => 'addons.unsupported_outlines_install',
            },
            params: {'name': name},
          ),
        );

    switch (state) {
      case _Unread() || _Working():
        return null;
      case _Unreadable(:final why):
        return AddonLine(AddonLineTone.red, why(loc));
      case _Installed(
        :final secondRabbitFx,
        :final fileMissing,
        :final notDownloaded,
        :final refused,
        :final offBecause,
        :final launcherWillAsk,
      ):
        if (secondRabbitFx != null) {
          return AddonLine(
            AddonLineTone.amber,
            loc.t(
              'addons.second_rabbitfx',
              params: {'mod': secondRabbitFx.name},
            ),
            link: loc.t('addons.show'),
            onLink: () => _showOther(context, secondRabbitFx),
          );
        }
        if (fileMissing) {
          return AddonLine(
            AddonLineTone.amber,
            loc.t('addons.reshade_file_gone'),
          );
        }
        if (notDownloaded) {
          return AddonLine(
            AddonLineTone.red,
            loc.t('addons.update_not_downloaded'),
          );
        }
        if (refused != null) return unsupported(refused, installed: true);
        if (offBecause != null) {
          return AddonLine(
            AddonLineTone.calm,
            loc.t(
              'addons.off_because',
              params: {'other': addonTitle(offBecause).name},
            ),
          );
        }
        if (launcherWillAsk) {
          return AddonLine(AddonLineTone.calm, loc.t('addons.reshade_asks'));
        }
        return null;
      case _Copied(:final foldersSet):
        return foldersSet
            ? AddonLine(AddonLineTone.calm, loc.t('addons.copy'))
            : noFolders();
      case _NotInstalled(
        :final notDownloaded,
        :final foldersSet,
        :final refused,
      ):
        if (!foldersSet) return noFolders();
        if (notDownloaded) {
          return AddonLine(
            AddonLineTone.red,
            loc.t('addons.install_not_downloaded'),
          );
        }
        if (refused != null) return unsupported(refused, installed: false);
        return id == AddonId.reShade
            ? AddonLine(AddonLineTone.calm, loc.t('addons.reshade_risk'))
            : null;
    }
  }

  /// The row at the bottom: the running job, or Update, Repair or Report with the settings and the menu.
  Widget? _foot(BuildContext context, _CardState state) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final name = addonTitle(id).name;

    Widget report(_Refusal refused) => OutlinedButton(
      style: smallButtonStyle(context),
      onPressed: () => unawaited(
        reportAddon(
          loc,
          context.notify,
          id,
          version: refused.version,
          files: refused.files,
          noOutlines: refused.noOutlines,
          opener: urlOpener,
        ),
      ),
      child: Text(loc.t('addons.report')),
    );
    void press() => unawaited(AddonJobPress.of(context).update(id));
    Widget update({required bool again}) {
      if (again) {
        return OutlinedButton.icon(
          style: smallButtonStyle(context),
          onPressed: press,
          icon: const Icon(Icons.refresh_rounded),
          label: Text(loc.t('notifications.actions.retry')),
        );
      }
      final tone = palette.badgeUpdate;
      return OutlinedButton(
        style: smallButtonStyle(context).copyWith(
          backgroundColor: WidgetStatePropertyAll(tone.background),
          foregroundColor: WidgetStatePropertyAll(tone.foreground),
          side: WidgetStatePropertyAll(
            BorderSide(color: tone.border ?? palette.outline),
          ),
          textStyle: WidgetStatePropertyAll(
            Theme.of(context).textTheme.labelMedium
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        onPressed: press,
        child: Text(loc.t('addons.update')),
      );
    }

    switch (state) {
      case _Working(:final work):
        return _WorkRow(work: work);
      case _NotInstalled(:final refused?, foldersSet: true):
        return Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(height: 30, child: report(refused)),
        );
      case _Installed(
        :final folder,
        :final secondRabbitFx,
        :final fileMissing,
        :final hasUpdate,
        :final notDownloaded,
        :final refused,
        :final previous,
        :final downloading,
      ):
        final icon = smallButtonStyle(context, iconOnly: true).copyWith(
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? palette.text3.withValues(alpha: 0.45)
                : palette.text3,
          ),
        );
        return SizedBox(
          height: 30,
          child: Row(
            spacing: 8,
            children: [
              if (downloading != null)
                _WorkRow(work: downloading)
              else if (fileMissing)
                OutlinedButton(
                  style: smallButtonStyle(context),
                  onPressed: press,
                  child: Text(loc.t('addons.repair')),
                )
              else if (hasUpdate)
                update(again: notDownloaded)
              // Beside the line that says why, and that one gives way to a second RabbitFX.
              else if (refused != null && secondRabbitFx == null)
                report(refused),
              const Spacer(),
              if (addonHasSettings(id))
                Semantics(
                  label: loc.t('addons.settings_label', params: {'name': name}),
                  child: IconButton(
                    key: gearKey,
                    style: icon,
                    tooltip: loc.t('addons.settings'),
                    onPressed: () => unawaited(
                      showAddonSettings(context, id, urlOpener: urlOpener),
                    ),
                    icon: const Icon(Icons.settings_outlined, size: 16),
                  ),
                ),
              Semantics(
                label: loc.t('addons.more_label', params: {'name': name}),
                child: Builder(
                  builder: (button) => IconButton(
                    key: moreKey,
                    style: icon,
                    tooltip: loc.t('addons.more'),
                    // Most of the menu starts a job, and there is one at a time.
                    onPressed: downloading == null
                        ? () => _openMenu(button, folder, canGoBack: previous)
                        : null,
                    icon: const Icon(Icons.more_horiz_rounded, size: 16),
                  ),
                ),
              ),
            ],
          ),
        );
      case _:
        return null;
    }
  }

  void _openMenu(
    BuildContext button,
    String folder, {
    required bool canGoBack,
  }) {
    final loc = button.loc;
    final notify = button.notify;
    final container = ProviderScope.containerOf(button, listen: false);
    final press = AddonJobPress.of(button);
    final box = button.findRenderObject()! as RenderBox;
    unawaited(
      showZenithMenu(
        button,
        title: addonTitle(id).name,
        anchor: box.localToGlobal(Offset.zero) & box.size,
        items: [
          if (addonCatalog[id] case final mod?)
            ZenithMenuEntry(
              label: loc.t('addons.menu.open_page'),
              icon: Icons.explore_outlined,
              onSelected: () {
                // On top of the pages that are open in Browse, so going back leads to them.
                container
                    .read(marketplaceRoutesProvider.notifier)
                    .open(MarketplaceModRoute(mod.modId));
                container.read(destinationProvider.notifier).state =
                    AppDestination.browse;
              },
            )
          else
            ZenithMenuEntry(
              label: loc.t('addons.menu.open_reshade'),
              icon: Icons.open_in_new_rounded,
              onSelected: () => unawaited(
                openUrlOrReport(
                  loc,
                  notify,
                  'https://reshade.me',
                  opener: urlOpener,
                ),
              ),
            ),
          ZenithMenuEntry(
            label: loc.t('addons.menu.open_folder'),
            icon: Icons.folder_open_rounded,
            onSelected: () =>
                unawaited(openFolderOrReport(loc, notify, folder)),
          ),
          if (canGoBack)
            ZenithMenuEntry(
              label: loc.t('addons.menu.go_back'),
              icon: Icons.history_rounded,
              onSelected: () => unawaited(press.goBack(id)),
            ),
          ZenithMenuEntry(
            label: loc.t('addons.menu.uninstall'),
            icon: Icons.delete_outline_rounded,
            danger: true,
            onSelected: () => unawaited(press.uninstall(id)),
          ),
        ],
      ),
    );
  }

  /// Show it: the page of the mod that has the second RabbitFX, or its folder when it isn't in the library.
  void _showOther(BuildContext context, OtherRabbitFx other) {
    final container = ProviderScope.containerOf(context, listen: false);
    final mod = container
        .read(modsProvider)
        .where((mod) => mod.id == other.modId)
        .firstOrNull;
    if (mod != null) return showModPage(container, mod);
    unawaited(openFolderOrReport(context.loc, context.notify, other.folder));
  }
}

/// A version Zenith doesn't know, as a report names it.
typedef _Refusal = ({String? version, List<String> files, bool noOutlines});

/// What a card shows. The first of these that applies, so no two of them can show at once.
sealed class _CardState {
  const _CardState();

  /// The state of [id] as every provider has it now.
  static _CardState watch(WidgetRef ref, AddonId id) {
    final work = ref.watch(addonWorkProvider.select((work) => work[id]));
    if (work != null && !work.kind.isSetting) return _Working(work);
    if (id == AddonId.reShade) return _watchReShade(ref, work);
    if (!ref.watch(libraryProvider.select((library) => library.hasValue)) ||
        !ref.watch(addonsProvider.select((read) => read.hasValue))) {
      return const _Unread();
    }

    final page = ref.watch(
      addonPagesProvider.select((pages) => pages.of(id).page),
    );
    final newest = ref.watch(newestAddonProvider(id));
    final trouble = ref.watch(
      addonTroubleProvider.select((trouble) => trouble[id]),
    );
    final refusedFiles = trouble is AddonRefused ? trouble : null;
    final outlinesOnly =
        newest.supported && (refusedFiles?.noOutlines ?? false);
    final _Refusal? refused = newest.supported && !outlinesOnly
        ? null
        : (
            // The page's own version is the addon's, so it says nothing about No Outlines.
            version: outlinesOnly
                ? pickNoOutlinesFile(page?.currentFiles)?.version
                : newest.file?.version ?? page?.version,
            files:
                refusedFiles != null && refusedFiles.noOutlines == outlinesOnly
                ? refusedFiles.files
                : _filesOn(page),
            noOutlines: outlinesOnly,
          );
    final notDownloaded = trouble is AddonNotDownloaded;

    if (ref.watch(addonModsProvider.select((addons) => addons[id]))
        case final mod?) {
      final other = addonCatalog[id]!.clashesWith;
      // On as an ordinary mod it keeps this one off too.
      final otherIsOn =
          ref.watch(
            addonModsProvider.select(
              (addons) => addons[other]?.isActive ?? false,
            ),
          ) ||
          ref.watch(
            addonCopiesProvider.select(
              (copies) => copies.value?[other]?.mod.isActive ?? false,
            ),
          );
      final hasUpdate =
          !outlinesOnly && ref.watch(addonUpdateProvider(id)) != null;
      return _Installed(
        on: mod.isActive,
        folder: p.join(ref.watch(modsPathProvider), mod.id),
        secondRabbitFx: id == AddonId.rabbitFx && mod.isActive
            ? ref.watch(otherRabbitFxProvider).value?.firstOrNull
            : null,
        hasUpdate: hasUpdate,
        notDownloaded: notDownloaded && hasUpdate,
        refused: refused,
        offBecause: !mod.isActive && otherIsOn ? other : null,
        previous: ref.watch(previousAddonProvider(id)).value != null,
        downloading: _downloading(work),
      );
    }

    final copies = ref.watch(addonCopiesProvider);
    if (!copies.hasValue && !copies.hasError) return const _Unread();
    final foldersSet = ref.watch(addonFoldersSetProvider);
    if (copies.value?[id] case final copy?) {
      return _Copied(copy, foldersSet: foldersSet);
    }
    return _NotInstalled(
      foldersSet: foldersSet,
      notDownloaded: notDownloaded,
      refused: refused,
    );
  }

  /// ReShade's, which has no copies and nothing it clashes with.
  /// Its page only has the list of the game's UI, so it only counts while Keep filters off the UI is on.
  static _CardState _watchReShade(WidgetRef ref, AddonWork? work) {
    final read = ref.watch(reShadeProvider);
    if (read.hasError) {
      final record = read.error is ReShadeUnreadable
          ? ref.watch(reShadeStoreProvider).path
          : null;
      return _Unreadable(
        (loc) => record == null
            ? loc.t('addons.why.file')
            : addonRecordWhy(loc, record),
      );
    }
    final now = read.value;
    if (now == null) return const _Unread();
    const id = AddonId.reShade;
    final trouble = ref.watch(
      addonTroubleProvider.select((trouble) => trouble[id]),
    );
    final notDownloaded = trouble is AddonNotDownloaded;
    if (!now.installed) {
      return _NotInstalled(
        foldersSet: ref.watch(addonFoldersSetProvider),
        notDownloaded: notDownloaded,
      );
    }
    final newest = ref.watch(newestAddonProvider(id));
    final page = ref.watch(
      addonPagesProvider.select((pages) => pages.of(id).page),
    );
    final hasUpdate = ref.watch(reShadeHasUpdateProvider);
    return _Installed(
      on: now.on,
      folder: reShadeFolder(ref.watch(zzmiPathProvider)).path,
      fileMissing: now.fileMissing,
      hasUpdate: hasUpdate,
      notDownloaded: notDownloaded && hasUpdate,
      refused: !now.uiKept || newest.supported
          ? null
          : (
              version: newest.file?.version ?? page?.version,
              files: trouble is AddonRefused ? trouble.files : _filesOn(page),
              noOutlines: false,
            ),
      launcherWillAsk: now.launcherWillAsk,
      downloading: _downloading(work),
    );
  }

  /// [work] when it downloads something for a setting.
  /// A setting without a download only takes a moment, and showing that would flicker.
  static AddonWork? _downloading(AddonWork? work) =>
      work?.kind == AddonWorkKind.downloading ? work : null;

  static List<String> _filesOn(GbMod? page) => [
    for (final file in page?.currentFiles ?? const <GbFile>[]) ?file.file,
  ];
}

/// Nobody knows yet whether the addon is in the library, so no button is offered that may be the wrong one.
class _Unread extends _CardState {
  const _Unread();
}

/// What the disk has of ReShade can't be read, and [why] says so.
class _Unreadable extends _CardState {
  const _Unreadable(this.why);

  final String Function(AppLocalizations loc) why;
}

class _Working extends _CardState {
  const _Working(this.work);

  final AddonWork work;
}

class _Installed extends _CardState {
  const _Installed({
    required this.on,
    required this.folder,
    required this.hasUpdate,
    required this.notDownloaded,
    this.secondRabbitFx,
    this.refused,
    this.offBecause,
    this.previous = false,
    this.downloading,
    this.fileMissing = false,
    this.launcherWillAsk = false,
  });

  final bool on;

  /// The path of its folder.
  final String folder;

  /// The other RabbitFX the game loads, while this one is on.
  final OtherRabbitFx? secondRabbitFx;

  final bool hasUpdate;

  /// Whether the last try at its update couldn't fetch it.
  final bool notDownloaded;
  final _Refusal? refused;

  /// The addon that is on and keeps this one off.
  final AddonId? offBecause;

  /// Whether there is a version to go back to.
  final bool previous;

  /// The job that downloads something for one of its settings.
  final AddonWork? downloading;

  /// ReShade's file is gone while it is on, which keeps the game from starting.
  final bool fileMissing;

  /// The launcher still has to ask whether to keep ReShade.
  final bool launcherWillAsk;
}

/// It is in the library as an ordinary mod.
class _Copied extends _CardState {
  const _Copied(this.copy, {required this.foldersSet});

  final AddonCopy copy;
  final bool foldersSet;
}

class _NotInstalled extends _CardState {
  const _NotInstalled({
    required this.foldersSet,
    required this.notDownloaded,
    this.refused,
  });

  final bool foldersSet;
  final bool notDownloaded;
  final _Refusal? refused;
}

/// The picture of the addon's page, or its letters on its own ground until there is one.
/// ReShade has no page of its own, so it always has its logo, on a plain ground.
class _Banner extends ConsumerWidget {
  const _Banner({required this.id});

  final AddonId id;

  static const double _height = 150;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = ZenithPalette.of(context);
    final ground = addonGround(palette, id);
    // ReShade's is the page of its list of the UI, whose picture says nothing about ReShade.
    final page = id == AddonId.reShade
        ? null
        : ref.watch(addonPagesProvider.select((pages) => pages.of(id).page));
    final treatment = page == null
        ? ContentTreatment.omit
        : contentTreatment(
            page.effectiveVisibility,
            ref.watch(contentFilterProvider),
          );
    final letters = switch (id) {
      AddonId.rabbitFx => 'RFX',
      AddonId.censorRemover => 'CR',
      AddonId.hideUid => 'UID',
      AddonId.agentViewer => 'AV',
      AddonId.universalHideUi => 'HUI',
      AddonId.reShade => null,
    };
    final own = letters == null
        ? ColoredBox(
            color: ground.background,
            child: Center(
              child: Image.asset(
                'assets/addons/reshade.png',
                height: 100,
                filterQuality: FilterQuality.medium,
              ),
            ),
          )
        : DottedGround(
            ground: ground,
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                Positioned(
                  right: -6,
                  bottom: -26,
                  child: OutlinedInitials(
                    letters,
                    style: ZenithType.of(context).watermarkBanner,
                    color: ground.stroke,
                  ),
                ),
              ],
            ),
          );

    return ExcludeSemantics(
      child: Container(
        height: _height,
        foregroundDecoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.divider)),
        ),
        child: page?.coverImage == null || treatment == ContentTreatment.omit
            ? own
            : GbThumbnail(
                image: page!.coverImage,
                treatment: treatment,
                height: _height,
                width: double.infinity,
                minWidth: 530,
                placeholder: own,
              ),
      ),
    );
  }
}

/// What a job is doing, over how far its download is.
class _WorkRow extends StatelessWidget {
  const _WorkRow({required this.work});

  final AddonWork work;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final progress = work.progress;
    final percent = {'percent': '${((progress ?? 0) * 100).floor()}'};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 5,
      children: [
        Text(
          loc.t(switch (work.kind) {
            AddonWorkKind.installing when progress != null =>
              'addons.work.installing_percent',
            AddonWorkKind.installing => 'addons.work.installing',
            AddonWorkKind.updating when progress != null =>
              'addons.work.updating_percent',
            AddonWorkKind.updating => 'addons.work.updating',
            AddonWorkKind.repairing when progress != null =>
              'addons.work.repairing_percent',
            AddonWorkKind.repairing => 'addons.work.repairing',
            AddonWorkKind.restoring => 'addons.work.restoring',
            AddonWorkKind.uninstalling => 'addons.work.uninstalling',
            AddonWorkKind.moving => 'addons.work.moving',
            AddonWorkKind.saving ||
            AddonWorkKind.downloading => 'addons.work.saving',
          }, params: percent),
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: palette.text2),
        ),
        ExcludeSemantics(
          child: SizedBox(
            width: 150,
            height: 6,
            child: ProgressTrack(value: progress, height: 6),
          ),
        ),
      ],
    );
  }
}

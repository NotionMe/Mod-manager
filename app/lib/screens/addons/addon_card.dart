import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../models/addon.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gb_file.dart';
import '../../services/addons/addon_catalog.dart';
import '../../services/addons/addon_copies.dart';
import '../../services/addons/addon_report.dart';
import '../../services/addons/addon_versions.dart';
import '../../services/gamebanana/content_filter.dart';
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
import 'addon_press.dart';

/// One addon on the Addons page: its picture, what it does, and the one or two things the user can do with it now.
///
/// While a job runs it shows only that, since none of the rest applies until the job ends.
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
    final spec = addonCatalog[id]!;
    final state = _CardState.watch(ref, id);

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: spec.name,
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
                                  spec.name,
                                  style: text.titleSmall?.copyWith(
                                    color: palette.text,
                                  ),
                                ),
                                Text(
                                  loc.t(
                                    'addons.by',
                                    params: {'author': spec.author},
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
                        loc.t(switch (id) {
                          AddonId.rabbitFx => 'addons.rabbitfx_description',
                          AddonId.censorRemover =>
                            'addons.censor_remover_description',
                        }),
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
    final name = addonCatalog[id]!.name;
    AddonJobPress press() => AddonJobPress.of(context);
    Widget install(String label, IconData icon, {bool on = true}) =>
        OutlinedButton.icon(
          style: smallButtonStyle(context),
          onPressed: on ? () => unawaited(press().install(id)) : null,
          icon: Icon(icon),
          label: Text(label),
        );

    return switch (state) {
      _Unread() || _Working() => null,
      _Installed(:final mod) => ZenithSwitch(
        value: mod.isActive,
        semanticLabel: loc.t(
          mod.isActive ? 'addons.turn_off' : 'addons.turn_on',
          params: {'name': name},
        ),
        onChanged: (on) => unawaited(
          pressAddonSwitch(
            ProviderScope.containerOf(context, listen: false),
            context.notify,
            loc,
            id,
            turnOn: on,
            askOver: context,
          ),
        ),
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
    final name = addonCatalog[id]!.name;

    Widget noFolders() => _Line(
      _LineTone.calm,
      loc.t('addons.no_folders'),
      link: loc.t('notifications.actions.open_settings'),
      onLink: () => openSettings(container),
    );
    Widget unsupported(_Refusal refused, {required bool installed}) => _Line(
      _LineTone.amber,
      loc.t(
        switch ((refused.noOutlines, installed)) {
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
      case _Installed(
        :final secondRabbitFx,
        :final notDownloaded,
        :final refused,
        :final offBecause,
      ):
        if (secondRabbitFx != null) {
          return _Line(
            _LineTone.amber,
            loc.t(
              'addons.second_rabbitfx',
              params: {'mod': secondRabbitFx.name},
            ),
            link: loc.t('addons.show'),
            onLink: () => _showOther(context, secondRabbitFx),
          );
        }
        if (notDownloaded) {
          return _Line(_LineTone.red, loc.t('addons.update_not_downloaded'));
        }
        if (refused != null) return unsupported(refused, installed: true);
        if (offBecause != null) {
          return _Line(
            _LineTone.calm,
            loc.t(
              'addons.off_because',
              params: {'other': addonCatalog[offBecause]!.name},
            ),
          );
        }
        return null;
      case _Copied(:final foldersSet):
        return foldersSet
            ? _Line(_LineTone.calm, loc.t('addons.copy'))
            : noFolders();
      case _NotInstalled(
        :final notDownloaded,
        :final foldersSet,
        :final refused,
      ):
        if (!foldersSet) return noFolders();
        if (notDownloaded) {
          return _Line(_LineTone.red, loc.t('addons.install_not_downloaded'));
        }
        return refused == null ? null : unsupported(refused, installed: false);
    }
  }

  /// The row at the bottom: the running job, or Update or Report with the settings and the menu.
  Widget? _foot(BuildContext context, _CardState state) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final name = addonCatalog[id]!.name;

    Widget report(_Refusal refused) => OutlinedButton(
      style: smallButtonStyle(context),
      onPressed: () => unawaited(
        openUrlOrReport(
          loc,
          context.notify,
          '${addonReportUrl(id, version: refused.version, files: refused.files, noOutlines: refused.noOutlines)}',
          opener: urlOpener,
        ),
      ),
      child: Text(loc.t('addons.report')),
    );
    Widget update({required bool again}) {
      void press() => unawaited(AddonJobPress.of(context).update(id));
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
        :final mod,
        :final secondRabbitFx,
        update: final file,
        :final notDownloaded,
        :final refused,
        :final previous,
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
              if (file != null)
                update(again: notDownloaded)
              // Beside the line that says why, and that one gives way to a second RabbitFX.
              else if (refused != null && secondRabbitFx == null)
                report(refused),
              const Spacer(),
              Semantics(
                label: loc.t('addons.settings_label', params: {'name': name}),
                child: IconButton(
                  key: gearKey,
                  style: icon,
                  tooltip: loc.t('addons.settings'),
                  onPressed: null,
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
                    onPressed: () =>
                        _openMenu(button, mod, canGoBack: previous),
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

  void _openMenu(BuildContext button, ModInfo mod, {required bool canGoBack}) {
    final loc = button.loc;
    final notify = button.notify;
    final container = ProviderScope.containerOf(button, listen: false);
    final press = AddonJobPress.of(button);
    final box = button.findRenderObject()! as RenderBox;
    unawaited(
      showZenithMenu(
        button,
        title: addonCatalog[id]!.name,
        anchor: box.localToGlobal(Offset.zero) & box.size,
        items: [
          ZenithMenuEntry(
            label: loc.t('addons.menu.open_page'),
            icon: Icons.explore_outlined,
            onSelected: () {
              container.read(marketplaceOpenModProvider.notifier).state =
                  addonCatalog[id]!.modId;
              container.read(destinationProvider.notifier).state =
                  AppDestination.browse;
            },
          ),
          ZenithMenuEntry(
            label: loc.t('addons.menu.open_folder'),
            icon: Icons.folder_open_rounded,
            onSelected: () => unawaited(
              openFolderOrReport(
                loc,
                notify,
                p.join(container.read(modsPathProvider), mod.id),
              ),
            ),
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
    if (ref.watch(addonWorkProvider.select((work) => work[id]))
        case final work?) {
      return _Working(work);
    }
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
                : [
                    for (final file in page?.currentFiles ?? const <GbFile>[])
                      ?file.file,
                  ],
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
      final update = outlinesOnly ? null : ref.watch(addonUpdateProvider(id));
      return _Installed(
        mod: mod,
        secondRabbitFx: id == AddonId.rabbitFx && mod.isActive
            ? ref.watch(otherRabbitFxProvider).value?.firstOrNull
            : null,
        update: update,
        notDownloaded: notDownloaded && update != null,
        refused: refused,
        offBecause: !mod.isActive && otherIsOn ? other : null,
        previous: ref.watch(previousAddonProvider(id)).value != null,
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
}

/// Nobody knows yet whether the addon is in the library, so no button is offered that may be the wrong one.
class _Unread extends _CardState {
  const _Unread();
}

class _Working extends _CardState {
  const _Working(this.work);

  final AddonWork work;
}

class _Installed extends _CardState {
  const _Installed({
    required this.mod,
    required this.secondRabbitFx,
    required this.update,
    required this.notDownloaded,
    required this.refused,
    required this.offBecause,
    required this.previous,
  });

  final ModInfo mod;

  /// The other RabbitFX the game loads, while this one is on.
  final OtherRabbitFx? secondRabbitFx;

  /// The file Update writes, null when there is no update.
  final GbFile? update;

  /// Whether the last try at [update] couldn't fetch it.
  final bool notDownloaded;
  final _Refusal? refused;

  /// The addon that is on and keeps this one off.
  final AddonId? offBecause;

  /// Whether there is a version to go back to.
  final bool previous;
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
    required this.refused,
  });

  final bool foldersSet;
  final bool notDownloaded;
  final _Refusal? refused;
}

/// The picture of the addon's page, or its letters on its own ground until there is one.
class _Banner extends ConsumerWidget {
  const _Banner({required this.id});

  final AddonId id;

  static const double _height = 150;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = ZenithPalette.of(context);
    final ground = addonGround(palette, id);
    final page = ref.watch(
      addonPagesProvider.select((pages) => pages.of(id).page),
    );
    final treatment = page == null
        ? ContentTreatment.omit
        : contentTreatment(
            page.effectiveVisibility,
            ref.watch(contentFilterProvider),
          );
    final letters = DottedGround(
      ground: ground,
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned(
            right: -6,
            bottom: -26,
            child: OutlinedInitials(
              switch (id) {
                AddonId.rabbitFx => 'RFX',
                AddonId.censorRemover => 'CR',
              },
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
            ? letters
            : GbThumbnail(
                image: page!.coverImage,
                treatment: treatment,
                height: _height,
                width: double.infinity,
                minWidth: 530,
                placeholder: letters,
              ),
      ),
    );
  }
}

enum _LineTone { amber, red, calm }

/// An icon, a sentence and sometimes a link after it.
class _Line extends StatelessWidget {
  const _Line(this.tone, this.message, {this.link, this.onLink});

  final _LineTone tone;
  final String message;
  final String? link;
  final VoidCallback? onLink;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final (ink, accent, linkInk) = switch (tone) {
      _LineTone.amber => (
        palette.attention.foreground,
        palette.attentionTile.foreground,
        palette.attentionTile.foreground,
      ),
      _LineTone.red => (
        palette.noteMissing.foreground,
        palette.badgeMissing.foreground,
        palette.badgeMissing.foreground,
      ),
      _LineTone.calm => (palette.text3, palette.text3, palette.textProse),
    };
    final style = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: ink, height: 1.5);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            tone == _LineTone.calm
                ? Icons.info_outline_rounded
                : Icons.warning_amber_rounded,
            size: 14,
            color: accent,
          ),
        ),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: link == null ? message : '$message '),
                if (link != null)
                  WidgetSpan(
                    alignment: PlaceholderAlignment.baseline,
                    baseline: TextBaseline.alphabetic,
                    child: ZenithLink(
                      link!,
                      onTap: onLink!,
                      style: style?.copyWith(
                        color: linkInk,
                        decoration: TextDecoration.underline,
                        decorationColor: linkInk,
                      ),
                    ),
                  ),
              ],
            ),
            style: style,
          ),
        ),
      ],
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
            AddonWorkKind.restoring => 'addons.work.restoring',
            AddonWorkKind.uninstalling => 'addons.work.uninstalling',
            AddonWorkKind.moving => 'addons.work.moving',
            AddonWorkKind.saving => 'addons.work.saving',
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

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/core/constants.dart';
import 'package:zenith/l10n/app_localizations.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/screens/addons/addons_screen.dart';
import 'package:zenith/screens/components/launch_update_check_host.dart';
import 'package:zenith/screens/components/library_actions_host.dart';
import 'package:zenith/screens/components/load_failed_notice.dart';
import 'package:zenith/screens/components/zenith_switch.dart';
import 'package:zenith/screens/shell/app_sidebar.dart';
import 'package:zenith/services/addons/addon_catalog.dart';
import 'package:zenith/services/download/download_queue.dart';
import 'package:zenith/services/origin_write.dart';
import 'package:zenith/services/platform_service.dart' show TrashResult;
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/marketplace_providers.dart';
import 'package:zenith/utils/notifications.dart';
import 'package:zenith/utils/state_providers.dart';

import 'support/addon_archives.dart';
import 'support/addons_page_rig.dart';
import 'support/all_mods_harness.dart' show loadTableFonts;
import 'support/breaking_snapshots.dart';
import 'support/download_queue_rig.dart';
import 'support/fake_http_transport.dart';
import 'support/localized_harness.dart';
import 'support/temp_library.dart';

const _rabbit = AddonId.rabbitFx;
const _censor = AddonId.censorRemover;

/// A file that came after the ones the captured pages list.
const _newerFile = 2000000;

/// ReShade as its card would have it, without a launcher.
class _ReShadeOn extends ReShadeNotifier {
  @override
  Future<ReShadeState> build() async =>
      const ReShadeState(installed: true, on: true);
}

void main() {
  late AddonsPageRig addons;
  late TempLibrary library;
  late FakeHttpTransport http;
  late List<String> opened;

  setUp(() async {
    addons = await AddonsPageRig.create();
    AddonsPageRig(:library, :http, :opened) = addons;
  });

  for (final code in ['en', 'uk']) {
    group('a card, in $code,', () {
      final locale = Locale(code);
      late AppLocalizations loc;

      setUpAll(() async {
        loc = AppLocalizations(locale);
        await loc.load();
      });

      String t(String key, [Map<String, String> params = const {}]) =>
          loc.t('addons.$key', params: params);

      testWidgets('offers Install', (tester) async {
        final container = await addons.open(tester);
        await addons.pump(tester, container, locale: locale);

        for (final id in AddonId.mods) {
          expect(enabled(tester, button(id, t('install'))), isTrue);
          expect(text(id, t('${id.key}_description')), findsOneWidget);
          expect(toggle(id), findsNothing);
          expect(more(id), findsNothing);
        }
      });

      testWidgets('can not install without folders, and says why', (
        tester,
      ) async {
        final container = await addons.open(
          tester,
          pages: false,
          folders: false,
        );
        addons.everyPage();
        await addons.pump(tester, container, locale: locale);

        expect(enabled(tester, button(_rabbit, t('install'))), isFalse);
        expect(text(_rabbit, t('no_folders')), findsOneWidget);
        await press(
          tester,
          inCard(
            _rabbit,
            find.text(loc.t('notifications.actions.open_settings')),
          ),
        );
        expect(container.read(destinationProvider), AppDestination.settings);
      });

      testWidgets('shows running work and nothing to press', (tester) async {
        final container = await addons.open(tester, installed: {_censor});
        container.read(addonWorkProvider.notifier).state = {
          _rabbit: (kind: AddonWorkKind.installing, progress: 0.46),
          _censor: (kind: AddonWorkKind.updating, progress: null),
        };
        await addons.pump(tester, container, locale: locale);

        expect(
          text(_rabbit, t('work.installing_percent', {'percent': '46'})),
          findsOneWidget,
        );
        expect(text(_censor, t('work.updating')), findsOneWidget);
        for (final id in [_rabbit, _censor]) {
          expect(
            inCard(id, find.byWidgetPredicate((w) => w is ButtonStyleButton)),
            findsNothing,
          );
          expect(toggle(id), findsNothing);
        }
      });

      testWidgets('keeps its switch and settings while one is turned on', (
        tester,
      ) async {
        final container = await addons.open(tester, installed: {_censor});
        await addons.pump(tester, container, locale: locale);
        bool opens(Finder button) =>
            tester.widget<IconButton>(button).onPressed != null;
        expect(opens(more(_censor)), isTrue);

        container.read(addonWorkProvider.notifier).state = {
          _censor: (kind: AddonWorkKind.downloading, progress: null),
        };
        await tester.pump();
        expect(text(_censor, t('work.saving')), findsOneWidget);
        expect(toggle(_censor), findsOneWidget);
        expect(opens(gear(_censor)), isTrue);
        expect(opens(more(_censor)), isFalse);

        // Without a download it only takes a moment, and the card would flicker.
        container.read(addonWorkProvider.notifier).state = {
          _censor: (kind: AddonWorkKind.saving, progress: null),
        };
        await tester.pump();
        expect(text(_censor, t('work.saving')), findsNothing);
        expect(toggle(_censor), findsOneWidget);
        expect(opens(gear(_censor)), isTrue);
        expect(opens(more(_censor)), isTrue);
      });

      testWidgets('has its switch, its settings and its menu', (tester) async {
        final container = await addons.open(
          tester,
          installed: {_rabbit},
          on: {_rabbit},
        );
        await addons.pump(tester, container, locale: locale);

        expect(tester.widget<ZenithSwitch>(toggle(_rabbit)).value, isTrue);
        expect(gear(_rabbit), findsOneWidget);
        expect(button(_rabbit, t('update')), findsNothing);

        await press(tester, more(_rabbit));
        await settleIo(tester);
        expect(find.text(t('menu.open_page')), findsOneWidget);
        expect(find.text(t('menu.open_folder')), findsOneWidget);
        expect(find.text(t('menu.uninstall')), findsOneWidget);
        // There is no older version to go back to.
        expect(find.text(t('menu.go_back')), findsNothing);

        await press(tester, find.text(t('menu.open_page')));
        await settleIo(tester);
        expect(container.read(destinationProvider), AppDestination.browse);
        expect(
          container.read(marketplaceOpenModProvider),
          addonCatalog[_rabbit]!.modId,
        );
      });

      testWidgets('of Universal Hide UI has no settings to open', (
        tester,
      ) async {
        final container = await addons.open(
          tester,
          installed: {...AddonId.mods},
        );
        await addons.pump(tester, container, locale: locale);

        for (final id in AddonId.mods) {
          expect(toggle(id), findsOneWidget);
          expect(
            gear(id),
            id == AddonId.universalHideUi ? findsNothing : findsOneWidget,
          );
        }
        await press(tester, more(AddonId.universalHideUi));
        await settleIo(tester);
        expect(find.text(t('menu.uninstall')), findsOneWidget);
        expect(find.text(t('settings')), findsNothing);
      });

      testWidgets('of a HideUID too old for its settings offers Update', (
        tester,
      ) async {
        addons.folderOf(AddonId.hideUid, files: oldHideUidFiles());
        final container = await addons.open(
          tester,
          installed: {AddonId.hideUid},
        );
        await addons.pump(tester, container, locale: locale);
        await until(
          tester,
          () => button(AddonId.hideUid, t('update')).evaluate().isNotEmpty,
          'its shape is read',
        );
        expect(enabled(tester, button(AddonId.hideUid, t('update'))), isTrue);
      });

      testWidgets('offers a newer version', (tester) async {
        final container = await addons.open(
          tester,
          installed: {_rabbit},
          fileIds: {_rabbit: 10},
        );
        await addons.pump(tester, container, locale: locale);
        expect(enabled(tester, button(_rabbit, t('update'))), isTrue);
      });

      testWidgets('of a mod in the library offers to move it here', (
        tester,
      ) async {
        final container = await addons.open(tester, copies: {_rabbit});
        await addons.pump(tester, container, locale: locale);

        expect(enabled(tester, button(_rabbit, t('move'))), isTrue);
        expect(text(_rabbit, t('copy')), findsOneWidget);
        expect(button(_rabbit, t('install')), findsNothing);
      });

      testWidgets('warns about a second RabbitFX, only while it is on', (
        tester,
      ) async {
        writeAddonFolder(library.modFolder('Ellen').path, {
          ...rabbitFxFiles(),
          'Ellen.ini': '[TextureOverrideEllen]\r\nhash = 1',
        });
        await tester.runAsync(() => library.service.activateMod('Ellen'));
        final container = await addons.open(
          tester,
          installed: {_rabbit},
          on: {_rabbit},
        );
        await addons.pump(tester, container, locale: locale);
        final line = t('second_rabbitfx', {'mod': 'Ellen'});
        await until(
          tester,
          () => text(_rabbit, line).evaluate().isNotEmpty,
          'the other one is found',
        );
        await press(tester, toggle(_rabbit));
        await until(
          tester,
          () => !container.read(addonModsProvider)[_rabbit]!.isActive,
          'it turns off',
        );
        expect(text(_rabbit, line), findsNothing);

        await press(tester, toggle(_rabbit));
        await until(
          tester,
          () => text(_rabbit, line).evaluate().isNotEmpty,
          'it is on again',
        );
        await press(tester, inCard(_rabbit, find.text(t('show'))));
        expect(container.read(destinationProvider), AppDestination.characters);
        expect(container.read(openModPageProvider)?.modId, 'Ellen');
        await closeCards(tester, container);
      });

      testWidgets('is off while the other one is on', (tester) async {
        final container = await addons.open(
          tester,
          installed: {_rabbit, _censor},
          on: {_rabbit},
        );
        await addons.pump(tester, container, locale: locale);
        expect(
          text(_censor, t('off_because', {'other': 'RabbitFX'})),
          findsOneWidget,
        );
      });

      testWidgets('of a version Zenith does not know offers a report', (
        tester,
      ) async {
        addons.page(_rabbit, fileId: _newerFile, fileName: 'rabbit_new.zip');
        addons.page(_censor, fileId: _newerFile);
        final container = await addons.open(
          tester,
          installed: {_rabbit},
          refused: {
            _censor: (fileId: _newerFile, appVersion: AppConstants.appVersion),
          },
        );
        await addons.pump(tester, container, locale: locale);

        expect(text(_rabbit, t('unsupported')), findsOneWidget);
        expect(toggle(_rabbit), findsOneWidget);
        expect(button(_rabbit, t('update')), findsNothing);
        expect(text(_censor, t('unsupported_install')), findsOneWidget);
        expect(enabled(tester, button(_censor, t('install'))), isFalse);

        await press(tester, button(_rabbit, t('report')));
        await settleIo(tester);
        final url = Uri.parse(opened.single);
        expect(url.queryParameters['body'], contains('rabbit_new.zip'));
        expect(url.queryParameters['title'], contains('RabbitFX'));
        for (final path in [library.root.path, library.mods.path]) {
          expect(Uri.decodeFull(opened.single), isNot(contains(path)));
        }
      });

      testWidgets('of a failed download offers to try again', (tester) async {
        final container = await addons.open(
          tester,
          installed: {_censor},
          fileIds: {_censor: 10},
        );
        await addons.pump(tester, container, locale: locale);
        addons.offline(_rabbit);
        await press(tester, button(_rabbit, t('install')));
        await until(tester, () => idle(container), 'the install ends');
        await tester.pump();
        expect(text(_rabbit, t('install_not_downloaded')), findsOneWidget);
        expect(
          enabled(
            tester,
            button(_rabbit, loc.t('notifications.actions.retry')),
          ),
          isTrue,
        );
        expect(button(_rabbit, t('install')), findsNothing);

        addons.page(_censor);
        addons.rig.transport.enqueueError(
          DownloadQueueRig.urlFor(addonFiles[_censor]!),
          const SocketException('gone'),
        );
        await press(tester, button(_censor, t('update')));
        await until(tester, () => idle(container), 'the update ends');
        await tester.pump();
        expect(text(_censor, t('update_not_downloaded')), findsOneWidget);
        expect(
          enabled(
            tester,
            button(_censor, loc.t('notifications.actions.retry')),
          ),
          isTrue,
        );
        expect(button(_censor, t('update')), findsNothing);
        // Nothing is said twice.
        expect(cards(container), isEmpty);
      });
    });
  }

  group('the banner', () {
    Finder banner() => find.bySemanticsLabel('Addons already in your library');

    for (final (code, names, stays, goesOff) in [
      (
        'en',
        'RabbitFX, Censor Remover, HideUID, Agent Viewer and Universal Hide UI were installed as ordinary mods.',
        'They stay on or off as they are.',
        'Censor Remover goes off',
      ),
      (
        'uk',
        'RabbitFX, Censor Remover, HideUID, Agent Viewer і Universal Hide UI встановлено як звичайні моди.',
        'Вони залишаться увімкненими або вимкненими, як є.',
        'Censor Remover вимкнеться',
      ),
    ]) {
      for (final both in [true, false]) {
        testWidgets(
          'names all five in $code, ${both ? 'RabbitFX and Censor Remover on' : 'only one of those on'}',
          (tester) async {
            final container = await addons.open(
              tester,
              copies: {...AddonId.mods},
              on: {...AddonId.mods}..removeAll({if (!both) _rabbit}),
            );
            await addons.pump(tester, container, locale: Locale(code));

            expect(find.textContaining(names), findsOneWidget);
            expect(
              find.textContaining(goesOff),
              both ? findsOneWidget : findsNothing,
            );
            expect(
              find.textContaining(stays),
              both ? findsNothing : findsOneWidget,
            );
          },
        );
      }
    }

    testWidgets('moves all five with one press', (tester) async {
      final container = await addons.open(
        tester,
        copies: {...AddonId.mods},
        on: {...AddonId.mods},
      );
      await addons.pump(tester, container);
      expect(
        find.text('5 of these are already in your library'),
        findsOneWidget,
      );

      await press(tester, find.text('Move them here'));
      await until(
        tester,
        () => idle(container) && container.read(addonModsProvider).length == 5,
        'all are moved',
      );
      await tester.pump();

      expect(banner(), findsNothing);
      for (final id in AddonId.mods) {
        expect(
          tester.widget<ZenithSwitch>(toggle(id)).value,
          id != _censor,
          reason: id.name,
        );
      }
      await closeCards(tester, container);
    });

    testWidgets('offers two copies, and moves them', (tester) async {
      final container = await addons.open(
        tester,
        copies: {_rabbit, _censor},
        on: {_rabbit, _censor},
      );
      await addons.pump(tester, container);
      expect(banner(), findsOneWidget);
      expect(
        find.text('2 of these are already in your library'),
        findsOneWidget,
      );
      expect(
        find.text(
          'RabbitFX and Censor Remover were installed as ordinary mods. Move them here, and Zenith sets them up and keeps '
          'them apart from what clashes. RabbitFX stays on and Censor Remover goes off, because the two can’t run '
          'together.',
        ),
        findsOneWidget,
      );

      await press(tester, find.text('Move them here'));
      await until(
        tester,
        () => idle(container) && container.read(addonModsProvider).length == 2,
        'both are moved',
        each: () {
          for (final id in [_rabbit, _censor]) {
            expect(button(id, 'Install'), findsNothing);
          }
          // Never a banner that counts only the one still to move.
          expect(find.textContaining('1 of these'), findsNothing);
        },
      );
      await tester.pump();
      expect(banner(), findsNothing);
      expect(tester.widget<ZenithSwitch>(toggle(_rabbit)).value, isTrue);
      expect(tester.widget<ZenithSwitch>(toggle(_censor)).value, isFalse);
      await closeCards(tester, container);
    });

    testWidgets('leaves one copy on or off as it is', (tester) async {
      final container = await addons.open(
        tester,
        copies: {_censor},
        on: {_censor},
      );
      await addons.pump(tester, container);
      expect(
        find.text('1 of these is already in your library'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Censor Remover was installed as an ordinary mod. Move it here, and Zenith sets it up and keeps it apart from '
          'what clashes. It stays on or off as it is.',
        ),
        findsOneWidget,
      );
      expect(find.text('Move it here'), findsOneWidget);
    });

    testWidgets('leaves two copies as they are when they do not clash', (
      tester,
    ) async {
      final container = await addons.open(
        tester,
        copies: {_rabbit, _censor},
        on: {_rabbit},
      );
      await addons.pump(tester, container);
      expect(
        find.textContaining('They stay on or off as they are.'),
        findsOneWidget,
      );
    });

    testWidgets('says what goes off beside an installed one', (tester) async {
      final container = await addons.open(
        tester,
        installed: {_rabbit},
        copies: {_censor},
        on: {_rabbit, _censor},
      );
      await addons.pump(tester, container);
      expect(
        find.textContaining('RabbitFX stays on and Censor Remover goes off'),
        findsOneWidget,
      );
    });

    testWidgets('goes with Not now, and the card keeps its button', (
      tester,
    ) async {
      final container = await addons.open(tester, copies: {_rabbit});
      await addons.pump(tester, container);
      await press(tester, find.text('Not now'));
      await until(tester, () => banner().evaluate().isEmpty, 'the banner goes');
      expect(button(_rabbit, 'Move here'), findsOneWidget);
    });
  });

  group('a job', () {
    testWidgets('goes on while the page is left, and never flashes', (
      tester,
    ) async {
      final container = await addons.open(tester);
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      await addons.pump(
        tester,
        container,
        around: (page) => ValueListenableBuilder(
          valueListenable: shown,
          builder: (_, on, _) => on ? page : const SizedBox(),
        ),
      );
      addons.page(_rabbit);
      final bytes = addons.zipped(rabbitFxFiles());
      final download = addons.rig.controlled(
        addonFiles[_rabbit]!,
        contentLength: bytes.length,
      );

      await press(tester, button(_rabbit, 'Install'));
      await until(
        tester,
        () => container.read(downloadQueueProvider).isNotEmpty,
        'the download starts',
      );
      shown.value = false;
      await tester.pump();
      expect(card(_rabbit), findsNothing);
      await tester.runAsync(() async {
        download.add(bytes.sublist(0, bytes.length ~/ 2));
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      shown.value = true;
      await tester.pump();
      expect(text(_rabbit, 'Installing'), findsOneWidget);

      await tester.runAsync(() async {
        download.add(bytes.sublist(bytes.length ~/ 2));
        await download.close();
      });
      await until(
        tester,
        () => idle(container),
        'it is installed',
        each: () => expect(button(_rabbit, 'Install'), findsNothing),
      );
      await tester.pump();
      expect(tester.widget<ZenithSwitch>(toggle(_rabbit)).value, isTrue);
      expect(library.has('RabbitFX', 'RabbitFX.ini'), isTrue);
      await closeCards(tester, container);
    });

    testWidgets('gives the newest version its shape and settings back', (
      tester,
    ) async {
      addons.folderOf(
        _rabbit,
        files: rabbitFxFiles()..remove('DISABLED/ShaderCacheSettings.ini'),
      );
      final container = await addons.open(tester, installed: {_rabbit});
      await tester.runAsync(
        () => container
            .read(addonsProvider.notifier)
            .change(
              (was) => was.withInstalled(
                _rabbit,
                AddonRecord(
                  uid: library.uidOf('RabbitFX')!,
                  folder: 'RabbitFX',
                  settings: const AddonSettings(shaderCache: true),
                ),
              ),
            ),
      );
      await addons.pump(tester, container);
      addons.page(_rabbit);
      addons.serve(addonFiles[_rabbit]!, rabbitFxFiles());
      await until(
        tester,
        () => button(_rabbit, 'Update').evaluate().isNotEmpty,
        'its shape is read',
      );
      await press(tester, button(_rabbit, 'Update'));
      await until(
        tester,
        () => idle(container),
        'it is updated',
        each: () => expect(button(_rabbit, 'Update'), findsNothing),
      );
      await tester.pump();
      expect(button(_rabbit, 'Update'), findsNothing);
      expect(
        library.has('RabbitFX', 'DISABLED/ShaderCacheSettings.ini'),
        isTrue,
      );
      expect(library.has('RabbitFX', 'ShaderCacheSettings.ini'), isTrue);

      await closeCards(tester, container);
      await press(tester, toggle(_rabbit));
      await until(
        tester,
        () => container.read(addonModsProvider)[_rabbit]!.isActive,
        'it turns on',
      );
      await closeCards(tester, container);
    });

    testWidgets('that updates offers the version before it, and goes back', (
      tester,
    ) async {
      final container = await addons.open(
        tester,
        installed: {_rabbit},
        fileIds: {_rabbit: 10},
      );
      await addons.pump(tester, container);
      addons.page(_rabbit);
      addons.serve(addonFiles[_rabbit]!, rabbitFxFiles(version: '8.0'));
      await press(tester, button(_rabbit, 'Update'));
      await until(tester, () => idle(container), 'it is updated');
      expect(library.read('RabbitFX', 'README.txt'), 'version 8.0');

      await press(tester, more(_rabbit));
      await settleIo(tester);
      await press(tester, find.text('Go back to the previous version'));
      await until(
        tester,
        () => library.read('RabbitFX', 'README.txt') == 'version 7.10',
        'the older one is back',
      );
      await until(tester, () => idle(container), 'the job ends');
      await tester.pump();
      expect(button(_rabbit, 'Update'), findsOneWidget);
    });

    testWidgets('that uninstalls leaves Install, or Move here for a copy', (
      tester,
    ) async {
      addons.folderOf(_rabbit, name: 'RabbitFX old');
      await tester.runAsync(
        () => library.writeOrigin('RabbitFX old', addons.originOf(_rabbit)),
      );
      final container = await addons.open(
        tester,
        installed: {_rabbit, _censor},
      );
      await addons.pump(tester, container);
      for (final (id, left) in [(_censor, 'Install'), (_rabbit, 'Move here')]) {
        await press(tester, more(id));
        await settleIo(tester);
        await press(tester, find.text('Uninstall'));
        await until(
          tester,
          () => !container.read(addonModsProvider).containsKey(id),
          'it goes',
        );
        await until(
          tester,
          () => idle(container),
          'the job ends',
          each: () {
            if (id == _rabbit) expect(button(id, 'Install'), findsNothing);
          },
        );
        await tester.pump();
        expect(button(id, left), findsOneWidget);
      }
      expect(library.trash.names, ['Censor Remover', 'RabbitFX']);
    });

    testWidgets('that the trash refuses can delete it for good', (
      tester,
    ) async {
      library.trash.answer = TrashResult.unavailable;
      final container = await addons.open(tester, installed: {_rabbit});
      await addons.pump(tester, container);
      await press(tester, more(_rabbit));
      await settleIo(tester);
      await press(tester, find.text('Uninstall'));
      await until(tester, () => cards(container).isNotEmpty, 'a card says so');
      await settleIo(tester);
      expect(toggle(_rabbit), findsOneWidget);
      await press(tester, find.text('Delete for good…'));
      await settleIo(tester);
      await press(tester, find.text('Delete for good'));
      await until(
        tester,
        () => button(_rabbit, 'Install').evaluate().isNotEmpty,
        'it is gone',
      );
      expect(library.modFolder('RabbitFX').existsSync(), isFalse);
      await closeCards(tester, container);
    });

    testWidgets('that breaks off halfway offers a Restore that works', (
      tester,
    ) async {
      final snapshots = BreakingSnapshots(library.snapshots.rootPath);
      final container = await addons.open(
        tester,
        installed: {_rabbit},
        fileIds: {_rabbit: 10},
        snapshots: snapshots,
      );
      await addons.pump(tester, container);
      addons.page(_rabbit);
      addons.serve(addonFiles[_rabbit]!, rabbitFxFiles(version: '8.0'));
      await press(tester, button(_rabbit, 'Update'));
      await until(
        tester,
        () => idle(container) && cards(container).isNotEmpty,
        'the update fails',
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('“RabbitFX” is broken and turned off'), findsOneWidget);

      snapshots.locked = false;
      Process.runSync('chmod', ['700', library.modFolder('RabbitFX').path]);
      await press(tester, find.text('Restore'));
      await until(
        tester,
        () => cards(container).any((c) => c.kind == NotificationKind.done),
        'it is restored',
      );
      expect(library.read('RabbitFX', 'README.txt'), 'version 7.10');
      await closeCards(tester, container);
    }, skip: Platform.isWindows);

    testWidgets('that finds a version Zenith does not know says so at once', (
      tester,
    ) async {
      final container = await addons.open(tester);
      await addons.pump(tester, container);
      addons.page(_rabbit);
      addons.serve(addonFiles[_rabbit]!, {'Changed.ini': 'x'});
      await press(tester, button(_rabbit, 'Install'));
      await until(tester, () => idle(container), 'the install ends');
      await tester.pump();
      expect(text(_rabbit, 'so it can’t be installed.'), findsOneWidget);
      expect(enabled(tester, button(_rabbit, 'Install')), isFalse);
      await press(tester, button(_rabbit, 'Report on GitHub'));
      await settleIo(tester);
      expect(
        Uri.parse(opened.single).queryParameters['body'],
        contains('Changed.ini'),
      );
    });

    testWidgets(
      'that installs beside an ordinary mod of the other says why it stays off',
      (tester) async {
        final container = await addons.open(
          tester,
          copies: {_censor},
          on: {_censor},
        );
        await addons.pump(tester, container);
        addons.page(_rabbit);
        addons.serve(addonFiles[_rabbit]!, rabbitFxFiles());
        await press(tester, button(_rabbit, 'Install'));
        await until(tester, () => idle(container), 'it is installed');
        await tester.pump();
        expect(tester.widget<ZenithSwitch>(toggle(_rabbit)).value, isFalse);
        expect(
          text(_rabbit, 'Off while Censor Remover is on.'),
          findsOneWidget,
        );
        await closeCards(tester, container);
      },
    );

    testWidgets(
      'that moves Censor Remover beside an ordinary RabbitFX says why it goes off',
      (tester) async {
        final container = await addons.open(
          tester,
          copies: {_rabbit, _censor},
          on: {_rabbit, _censor},
        );
        await addons.pump(tester, container);
        await press(tester, button(_censor, 'Move here'));
        await until(
          tester,
          () =>
              idle(container) &&
              container.read(addonModsProvider).containsKey(_censor),
          'it is moved',
        );
        await tester.pump();
        expect(tester.widget<ZenithSwitch>(toggle(_censor)).value, isFalse);
        expect(text(_censor, 'Off while RabbitFX is on.'), findsOneWidget);
        expect(button(_rabbit, 'Move here'), findsOneWidget);
        await closeCards(tester, container);
      },
    );

    testWidgets('that updates is not offered for a version that was refused', (
      tester,
    ) async {
      final container = await addons.open(
        tester,
        installed: {_rabbit},
        fileIds: {_rabbit: 10},
        refused: {
          _rabbit: (
            fileId: addonFiles[_rabbit]!,
            appVersion: AppConstants.appVersion,
          ),
        },
      );
      await addons.pump(tester, container);
      expect(button(_rabbit, 'Update'), findsNothing);
      expect(text(_rabbit, 'The one you have keeps working.'), findsOneWidget);
      expect(button(_rabbit, 'Report on GitHub'), findsOneWidget);
    });

    testWidgets('that starts clears what the one before it left', (
      tester,
    ) async {
      final container = await addons.open(tester);
      await addons.pump(tester, container);
      addons.offline(_rabbit);
      await press(tester, button(_rabbit, 'Install'));
      await until(
        tester,
        () => button(_rabbit, 'Try again').evaluate().isNotEmpty,
        'the install fails',
      );
      addons.page(_rabbit);
      addons.serve(addonFiles[_rabbit]!, rabbitFxFiles());
      await press(tester, button(_rabbit, 'Try again'));
      await until(
        tester,
        () => idle(container) && toggle(_rabbit).evaluate().isNotEmpty,
        'it is installed',
      );

      // A newer version is offered as any other, not as the download that failed.
      addons.everyPage(fileIds: {_rabbit: _newerFile});
      await press(tester, find.text('Check now'));
      await until(
        tester,
        () => button(_rabbit, 'Update').evaluate().isNotEmpty,
        'the update is offered',
      );
      expect(text(_rabbit, 'didn’t download'), findsNothing);
      await closeCards(tester, container);
    });

    testWidgets('that only No Outlines stops says that', (tester) async {
      final container = await addons.open(
        tester,
        installed: {_censor},
        fileIds: {_censor: 10},
      );
      await tester.runAsync(
        () => container
            .read(addonsProvider.notifier)
            .change(
              (was) => was.withInstalled(
                _censor,
                AddonRecord(
                  uid: library.uidOf('Censor Remover')!,
                  folder: 'Censor Remover',
                  settings: const AddonSettings(noOutlines: true),
                ),
              ),
            ),
      );
      await addons.pump(tester, container);
      addons.page(_censor);
      addons.serve(addonFiles[_censor]!, censorRemoverFiles());
      addons.serve(noOutlinesFile, {'Changed.ini': 'x'});
      await press(tester, button(_censor, 'Update'));
      await until(tester, () => idle(container), 'the update ends');
      await tester.pump();
      expect(text(_censor, 'No Outlines'), findsOneWidget);
      expect(button(_censor, 'Update'), findsNothing);
      await press(tester, button(_censor, 'Report on GitHub'));
      await settleIo(tester);
      final Uri(:queryParameters) = Uri.parse(opened.single);
      expect(queryParameters['title'], contains('No Outlines'));
      expect(queryParameters['body'], contains('Changed.ini'));
    });

    testWidgets('that can not turn it on says why', (tester) async {
      Directory(p.join(library.saveMods.path, 'RabbitFX')).createSync();
      final container = await addons.open(tester);
      await addons.pump(tester, container);
      addons.page(_rabbit);
      addons.serve(addonFiles[_rabbit]!, rabbitFxFiles());
      await press(tester, button(_rabbit, 'Install'));
      await until(
        tester,
        () => idle(container) && cards(container).isNotEmpty,
        'a card says so',
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('RabbitFX not turned on'), findsOneWidget);
      expect(tester.widget<ZenithSwitch>(toggle(_rabbit)).value, isFalse);
      await closeCards(tester, container);
    });
  });

  group('checking', () {
    testWidgets('reads the pages on the first visit, and on Check now', (
      tester,
    ) async {
      final container = await addons.open(
        tester,
        installed: {_rabbit},
        pages: false,
      );
      addons.everyPage();
      await addons.pump(tester, container);
      expect(http.requests, hasLength(5));
      expect(find.text('Checked for updates just now'), findsOneWidget);
      expect(button(_rabbit, 'Update'), findsNothing);

      addons.everyPage(fileIds: {_rabbit: _newerFile});
      await press(tester, find.text('Check now'));
      await settleIo(tester);
      expect(http.requests, hasLength(10));
      expect(button(_rabbit, 'Update'), findsOneWidget);
      expect(cards(container), isEmpty);
    });

    testWidgets('leaves the other cards right when one page fails', (
      tester,
    ) async {
      final container = await addons.open(
        tester,
        installed: {_rabbit, _censor},
      );
      await addons.pump(tester, container);
      addons.everyPage(fileIds: {_censor: _newerFile}, offline: {_rabbit});
      await press(tester, find.text('Check now'));
      await settleIo(tester);
      expect(button(_rabbit, 'Update'), findsNothing);
      expect(toggle(_rabbit), findsOneWidget);
      expect(button(_censor, 'Update'), findsOneWidget);
      expect(find.text("1 addon couldn't be checked"), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      await closeCards(tester, container);
    });

    testWidgets('offline says so, and the installed ones still switch', (
      tester,
    ) async {
      final container = await addons.open(
        tester,
        installed: {_rabbit},
        pages: false,
      );
      for (var i = 0; i < 2; i++) {
        AddonId.mods.forEach(addons.offline);
      }
      await addons.pump(tester, container);
      // Nobody asked for this one, so nothing is said.
      expect(cards(container), isEmpty);
      expect(find.text('Not checked since Zenith started'), findsOneWidget);
      await press(tester, find.text('Check now'));
      await settleIo(tester);
      expect(find.text("5 addons couldn't be checked"), findsOneWidget);

      await press(tester, toggle(_rabbit));
      await until(
        tester,
        () => container.read(addonModsProvider)[_rabbit]!.isActive,
        'it turns on',
      );
      await closeCards(tester, container);
    });

    Future<void> pumpHost(
      WidgetTester tester,
      ProviderContainer container,
      Widget Function(Widget child) host,
    ) async {
      await loadTableFonts(tester);
      await pumpLocalized(
        tester,
        host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  unawaited(LibraryActionsHost.of(context).checkForUpdates()),
              child: const Text('check'),
            ),
          ),
        ),
        container: container,
        settle: false,
      );
      await settleIo(tester);
    }

    testWidgets('all for updates covers the addons, with no other mods', (
      tester,
    ) async {
      final container = await addons.open(tester, installed: {_rabbit});
      await pumpHost(
        tester,
        container,
        (child) => LibraryActionsHost(
          updateFetcher: (_) async => throw StateError('no mods to check'),
          originWriter: (_, _) async => OriginWriteResult.writeFailed,
          child: child,
        ),
      );
      addons.everyPage(fileIds: {_rabbit: _newerFile});
      await press(tester, find.text('check'));
      await settleIo(tester);
      expect(http.requests, hasLength(10));
      expect(find.text('1 addon has an update'), findsOneWidget);
      expect(find.text('No updates found'), findsNothing);
      await press(tester, find.text('Review'));
      expect(container.read(destinationProvider), AppDestination.addons);

      addons.everyPage();
      await closeCards(tester, container);
      await press(tester, find.text('check'));
      await settleIo(tester);
      expect(find.text('No updates found'), findsOneWidget);
      await closeCards(tester, container);
    });

    testWidgets('at startup covers them too, once', (tester) async {
      final container = await addons.open(
        tester,
        installed: {_rabbit},
        pages: false,
      );
      container.read(updateCheckOnLaunchProvider.notifier).state = true;
      addons.everyPage(fileIds: {_rabbit: _newerFile});
      await pumpHost(
        tester,
        container,
        (child) => LaunchUpdateCheckHost(
          updateFetcher: (_) async => throw StateError('no mods to check'),
          originWriter: (_, _) async => OriginWriteResult.writeFailed,
          child: LibraryActionsHost(child: child),
        ),
      );
      expect(http.requests, hasLength(5));
      await until(
        tester,
        () => find.text('1 addon has an update').evaluate().isNotEmpty,
        'a card says so',
      );
      await tester.runAsync(
        () => container.read(libraryProvider.notifier).rescan(),
      );
      await settleIo(tester);
      expect(http.requests, hasLength(5));
      await closeCards(tester, container);
    });
  });

  testWidgets('the sidebar counts the ones that are on, under Loadouts', (
    tester,
  ) async {
    final container = await addons.open(
      tester,
      installed: {...AddonId.mods},
      on: {...AddonId.mods}..remove(_censor),
      overrides: [reShadeProvider.overrideWith(_ReShadeOn.new)],
    );
    container.read(destinationProvider.notifier).state =
        AppDestination.loadouts;
    await loadTableFonts(tester);
    await pumpLocalized(
      tester,
      const Row(children: [AppSidebar()]),
      container: container,
    );
    final row = find.ancestor(
      of: find.text('Addons'),
      matching: find.byType(Row),
    );
    expect(
      find.descendant(of: row.first, matching: find.text('5')),
      findsOneWidget,
      reason: 'four mods and ReShade',
    );
    expect(
      tester.getTopLeft(find.text('Addons')).dy,
      greaterThan(tester.getTopLeft(find.text('Loadouts')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Addons')).dy,
      lessThan(tester.getTopLeft(find.text('Browse')).dy),
    );
    await tester.tap(find.text('Addons'));
    expect(container.read(destinationProvider), AppDestination.addons);
  });

  testWidgets('a card asked for is scrolled into view', (tester) async {
    final container = await addons.open(tester, installed: {_rabbit, _censor});
    openAddon(container, AddonId.reShade);
    expect(container.read(destinationProvider), AppDestination.addons);
    await loadTableFonts(tester);
    // One column, with the last card far below the window.
    await pumpLocalized(
      tester,
      const AddonsScreen(),
      container: container,
      surfaceSize: const Size(520, 420),
    );
    expect(
      tester.getRect(card(AddonId.reShade)).bottom,
      lessThanOrEqualTo(420),
    );
    expect(container.read(addonInViewProvider), isNull);
  });

  testWidgets('a record that can not be read says so, with Try again', (
    tester,
  ) async {
    final record = File(p.join(library.root.path, 'addons.json'));
    final container = await addons.open(tester, installed: {_rabbit});
    final good = record.readAsStringSync();
    record.writeAsStringSync('{ not json');
    container.invalidate(addonsProvider);
    await addons.pump(tester, container);
    expect(find.byType(LoadFailedNotice), findsOneWidget);
    expect(card(_rabbit), findsNothing);
    record.writeAsStringSync(good);
    await press(tester, find.text('Try again'));
    await settleIo(tester);
    expect(toggle(_rabbit), findsOneWidget);
  });

  testWidgets('the keyboard reaches the switch and the menu', (tester) async {
    final semantics = tester.ensureSemantics();
    final container = await addons.open(tester, installed: {_rabbit});
    await addons.pump(tester, container);
    expect(find.bySemanticsLabel('Turn on RabbitFX'), findsOneWidget);
    expect(find.bySemanticsLabel('RabbitFX settings'), findsOneWidget);
    expect(find.bySemanticsLabel('More for RabbitFX'), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleIo(tester);
    expect(find.text('Uninstall'), findsOneWidget);
    semantics.dispose();
  });
}

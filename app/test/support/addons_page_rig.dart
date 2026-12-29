import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:zenith/core/constants.dart';
import 'package:zenith/models/addon.dart';
import 'package:zenith/models/mod_download.dart';
import 'package:zenith/models/mod_origin.dart';
import 'package:zenith/models/origin_enums.dart';
import 'package:zenith/screens/addons/addon_card.dart';
import 'package:zenith/screens/addons/addons_screen.dart';
import 'package:zenith/screens/components/zenith_switch.dart';
import 'package:zenith/screens/shell/app_sidebar.dart';
import 'package:zenith/services/addons/addon_catalog.dart';
import 'package:zenith/services/backup/snapshot_service.dart';
import 'package:zenith/services/gamebanana/gamebanana_client.dart';
import 'package:zenith/services/gamebanana/gamebanana_endpoints.dart';
import 'package:zenith/utils/addon_providers.dart';
import 'package:zenith/utils/notifications.dart';
import 'package:zenith/utils/state_providers.dart';

import 'addon_archives.dart';
import 'all_mods_harness.dart' show loadDisplayFont, loadTableFonts;
import 'download_queue_rig.dart';
import 'fake_http_transport.dart';
import 'fixtures.dart';
import 'localized_harness.dart';
import 'temp_library.dart';

const _rabbitFx = AddonId.rabbitFx;
const _censor = AddonId.censorRemover;
const _hideUid = AddonId.hideUid;
const _viewer = AddonId.agentViewer;
const _hideUi = AddonId.universalHideUi;

/// The files the captured pages list.
const addonFiles = {
  _rabbitFx: 1864930,
  _censor: 1916144,
  _hideUid: 1864527,
  _viewer: 1939872,
  _hideUi: 1916089,
};
const noOutlinesFile = 1656629;

/// What the archive of [id] holds. [version] is only in a text of it.
Map<String, String> filesOf(AddonId id, {String version = '1'}) => switch (id) {
  _rabbitFx => rabbitFxFiles(version: version),
  _censor => censorRemoverFiles(version: version),
  _hideUid => hideUidFiles(version: version),
  _viewer => agentViewerFiles(version: version),
  _hideUi => universalHideUiFiles(version: version),
  AddonId.reShade => notAMod(id),
};

/// The Addons page over a real library, with GameBanana and the downloads scripted.
class AddonsPageRig {
  AddonsPageRig._(this.library);

  final TempLibrary library;
  final DownloadQueueRig rig = DownloadQueueRig();
  final FakeHttpTransport http = FakeHttpTransport();

  /// The links the page opened in the browser.
  final List<String> opened = [];

  /// What the app is told when it asks whether the game runs.
  bool gameRuns = false;

  /// Call it from `setUp`, which runs outside the fake-async zone.
  static Future<AddonsPageRig> create() async {
    final library = await TempLibrary.create(prefix: 'zenith_addons_screen_');
    File(p.join(library.root.path, 'd3dx.ini'))
        .writeAsStringSync('[Rendering]\noverride_directory=ShaderFixes\n');
    final made = AddonsPageRig._(library);
    addTearDown(made.rig.dispose);
    return made;
  }

  Uri pageUrl(AddonId id) =>
      GameBananaEndpoints(gameId: AppConstants.gameBananaGameId)
          .modProfile(addonCatalog[id]!.modId);

  /// Answers one request for [id]'s page: as captured, or with another file of the addon.
  void page(AddonId id, {int? fileId, String? fileName}) {
    final json = jsonDecode(
      loadGbFixture('addon_page_${addonCatalog[id]!.modId}'),
    ) as Map<String, dynamic>;
    final own = (json['_aFiles'] as List)
        .cast<Map<String, dynamic>>()
        .singleWhere((file) => file['_idRow'] == addonFiles[id]);
    if (fileId != null) {
      own
        ..['_idRow'] = fileId
        ..['_sMd5Checksum'] = 'md5 of $fileId'
        ..['_sDownloadUrl'] = '${DownloadQueueRig.urlFor(fileId)}';
    }
    if (fileName != null) own['_sFile'] = fileName;
    http.enqueue(pageUrl(id), body: jsonEncode(json));
  }

  /// Answers one request for each addon's page. Those in [fileIds] have another file of the addon, and those in [offline] fail.
  void everyPage({
    Map<AddonId, int> fileIds = const {},
    Set<AddonId> offline = const {},
  }) {
    for (final id in AddonId.mods) {
      offline.contains(id) ? this.offline(id) : page(id, fileId: fileIds[id]);
    }
  }

  void offline(AddonId id) =>
      http.enqueueError(pageUrl(id), const SocketException('no route'));

  List<int> zipped(Map<String, String> files) {
    final zip = writeAddonZip(p.join(library.root.path, 'made.zip'), files);
    final bytes = zip.readAsBytesSync();
    zip.deleteSync();
    return bytes;
  }

  void serve(int fileId, Map<String, String> files) => rig.transport.enqueue(
    DownloadQueueRig.urlFor(fileId),
    body: zipped(files),
    chunkSize: 4096,
  );

  /// A mod folder with the files of [id], recorded as downloaded from its page.
  void folderOf(AddonId id, {String? name, Map<String, String>? files}) =>
      writeAddonFolder(
        library.modFolder(name ?? addonCatalog[id]!.folderName).path,
        files ?? filesOf(id, version: '7.10'),
      );

  ModOrigin originOf(AddonId id, {int? fileId}) => ModOrigin(
    source: 'gamebanana',
    provenance: OriginProvenance.downloaded,
    downloads: [
      ModDownload(
        modId: addonCatalog[id]!.modId,
        modIdConfidence: OriginConfidence.exact,
        fileId: fileId ?? addonFiles[id],
        fileName: switch (id) {
          _rabbitFx => 'v710.zip',
          _censor => 'censor_remover_v340.zip',
          _hideUid => 'hideuid_eb98e.7z',
          _viewer => 'agentviewer_v3_4_1.zip',
          _hideUi => 'universal_hide_ui_v340.zip',
          AddonId.reShade => notAMod(id),
        },
        versionLabel: id == _rabbitFx ? 'Main file' : 'Any other',
        versionConfidence: OriginConfidence.exact,
      ),
    ],
  );

  /// A container over the library, which has read everything the page needs.
  ///
  /// [installed] are addons and [copies] ordinary mods, both with their real files unless their folder is there already.
  /// [on] are turned on. Their recorded file is [fileIds]'s, else the one on their page.
  /// [settings] are only recorded, and put into no folder.
  /// With [pages], every page is read, from what the test queued or as captured.
  Future<ProviderContainer> open(
    WidgetTester tester, {
    Set<AddonId> installed = const {},
    Set<AddonId> copies = const {},
    Set<AddonId> on = const {},
    Map<AddonId, int> fileIds = const {},
    Map<AddonId, AddonSettings> settings = const {},
    Map<AddonId, ({int fileId, String appVersion})> refused = const {},
    Set<String> bannerHiddenFor = const {},
    bool pages = true,
    bool folders = true,
    SnapshotService? snapshots,
    List<Override> overrides = const [],
  }) async {
    final container = rig.container([
      ...library.overrides,
      ...overrides,
      isGameRunningProvider.overrideWithValue(() async => gameRuns),
      gameBananaClientProvider.overrideWithValue(
        GameBananaClient(transport: http, maxRetries: 0),
      ),
      if (snapshots != null)
        snapshotServiceProvider.overrideWithValue(snapshots),
    ]);
    addTearDown(container.dispose);
    await tester.runAsync(() async {
      for (final id in {...installed, ...copies}) {
        if (!library.modFolder(addonCatalog[id]!.folderName).existsSync()) {
          folderOf(id);
        }
      }
      // Gives each folder its uid.
      await library.service.getModsInfo();
      for (final id in {...installed, ...copies}) {
        await library.writeOrigin(
          addonCatalog[id]!.folderName,
          originOf(id, fileId: fileIds[id]),
        );
      }
      for (final id in on) {
        await library.service.activateMod(addonCatalog[id]!.folderName);
      }
      await library.addons.write(
        AddonsData(
          installed: {
            for (final id in installed)
              id: AddonRecord(
                uid: library.uidOf(addonCatalog[id]!.folderName)!,
                folder: addonCatalog[id]!.folderName,
                settings: settings[id] ?? const AddonSettings(),
              ),
          },
          refused: refused,
          bannerHiddenFor: bannerHiddenFor,
        ),
      );
      if (folders) {
        container.read(modsPathProvider.notifier).state = library.mods.path;
        container.read(zzmiPathProvider.notifier).state = library.root.path;
      }
      await container.read(libraryProvider.future);
      await container.read(addonsProvider.future);
      if (pages) {
        everyPage();
        await container.read(addonPagesProvider.notifier).refresh();
      }
    });
    return container;
  }

  Future<void> pump(
    WidgetTester tester,
    ProviderContainer container, {
    Locale locale = const Locale('en'),
    Widget Function(Widget page)? around,
  }) async {
    await loadTableFonts(tester);
    await loadDisplayFont(tester);
    final screen = AddonsScreen(
      urlOpener: (url) async {
        opened.add(url);
        return true;
      },
    );
    await pumpLocalized(
      tester,
      around?.call(screen) ??
          Row(
            children: [
              const SizedBox(width: AppSidebar.width),
              Expanded(child: screen),
            ],
          ),
      container: container,
      locale: locale,
      settle: false,
    );
    expectBuilt(AddonsScreen);
    await settleIo(tester);
  }
}

Finder card(AddonId id) =>
    find.byWidgetPredicate((w) => w is AddonCard && w.id == id);
Finder inCard(AddonId id, Finder what) =>
    find.descendant(of: card(id), matching: what);
Finder text(AddonId id, String text) => inCard(id, find.textContaining(text));
Finder button(AddonId id, String label) => inCard(
  id,
  find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  ),
);
Finder toggle(AddonId id) => inCard(id, find.byType(ZenithSwitch));
Finder gear(AddonId id) => inCard(id, find.byKey(AddonCard.gearKey));
Finder more(AddonId id) => inCard(id, find.byKey(AddonCard.moreKey));
bool enabled(WidgetTester tester, Finder button) =>
    tester.widget<ButtonStyleButton>(button).enabled;

/// Turns both clocks until [done], and runs [each] on every frame on the way.
Future<void> until(
  WidgetTester tester,
  bool Function() done,
  String why, {
  void Function()? each,
}) async {
  for (var i = 0; i < 2000 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pump(const Duration(milliseconds: 10));
    each?.call();
  }
  expect(done(), isTrue, reason: why);
}

Future<void> press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.runAsync(() async {
    await tester.tap(finder);
    await Future<void>.delayed(const Duration(milliseconds: 5));
  });
  await tester.pump();
}

bool idle(ProviderContainer container) =>
    container.read(addonWorkProvider).isEmpty;

List<AppNotification> cards(ProviderContainer container) =>
    container.read(notificationsProvider);

/// Lets every card on screen leave, so none is left waiting on the test's clock.
Future<void> closeCards(
  WidgetTester tester,
  ProviderContainer container,
) async {
  for (final card in cards(container)) {
    container.read(notificationsProvider.notifier).dismiss(card.id);
  }
  await settleIo(tester);
}

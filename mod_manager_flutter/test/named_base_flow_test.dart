import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/l10n/app_localizations.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/gamebanana/gb_file.dart';
import 'package:mod_manager_flutter/models/mod_ingest.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/screens/components/question_parts.dart';
import 'package:mod_manager_flutter/screens/dialogs/named_base_flow.dart';
import 'package:mod_manager_flutter/services/download/download_job.dart';
import 'package:mod_manager_flutter/services/download/download_queue.dart';
import 'package:mod_manager_flutter/services/download/download_service.dart';
import 'package:mod_manager_flutter/services/update_apply/update_applier.dart';
import 'package:mod_manager_flutter/services/update_apply/update_layout.dart';
import 'package:mod_manager_flutter/services/update_apply/update_prepare.dart';
import 'package:mod_manager_flutter/utils/notifications.dart';
import 'package:mod_manager_flutter/utils/marketplace_providers.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/breaking_snapshots.dart';
import 'support/library_override.dart';
import 'support/fake_download_transport.dart';
import 'support/localized_harness.dart';
import 'support/origin_shorthand.dart';
import 'support/recording_service.dart';
import 'support/system_temp.dart';
import 'support/temp_library.dart';
import 'support/named_base_write.dart';
import 'support/test_container.dart';

/// The base a dropped patch names, fetched and written in its own window (`fetchNamedBase`, `writeFetchedBase`), driven as the user meets
/// it: the archive's password asked again and declined, and the choice of the archive's folders.
void main() {
  const modName = 'Ellen';
  const ini = '[KeySwap]\nkey = VK_2\n';
  const wrongPassword = "That password didn't open the archive.";

  late TempLibrary temp;
  late RecordingService service;
  late FakeDownloadTransport transport;
  late ProviderContainer container;
  late Directory systemTemp;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_named_base_');
    service = RecordingService(temp);
    transport = FakeDownloadTransport();
    // The unpacks land in a folder of their own, so a second unpack or a leftover one can be seen.
    systemTemp = Directory(p.join(temp.root.path, 'system_temp'))..createSync();
    IOOverrides.global = SystemTempIn(systemTemp);
  });
  tearDown(() => IOOverrides.global = null);

  List<String> unpacksLeft() => [
        for (final entry in systemTemp.listSync())
          if (p.basename(entry.path).startsWith('zzz_archive_extract_')) p.basename(entry.path),
      ];

  /// What the downloads folder holds: the archive until the write is done with it.
  List<String> archivesLeft() {
    final downloads = Directory(p.join(temp.root.path, 'downloads'));
    return downloads.existsSync() ? [for (final f in downloads.listSync().whereType<File>()) p.basename(f.path)] : [];
  }

  GbFile serveBytes(int fileId, List<int> body) {
    final url = Uri.parse('https://gamebanana.com/dl/$fileId');
    transport.enqueue(url, body: body);
    return GbFile(idRow: fileId, file: 'ellen$fileId.zip', filesize: body.length, downloadUrl: '$url');
  }

  GbFile serve(int fileId, Map<String, String> files) {
    final archive = Archive();
    for (final entry in files.entries) {
      final bytes = utf8.encode(entry.value);
      archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
    }
    return serveBytes(fileId, ZipEncoder().encode(archive));
  }

  Future<ModInfo> installed(WidgetTester tester, {ModIngest? ingest}) async {
    final origin = originFixture(
      modId: 100,
      modIdConfidence: OriginConfidence.exact,
      fileId: 1,
      versionConfidence: OriginConfidence.exact,
      ingest: ingest,
    );
    temp.write(modName, 'Ellen.ini', '[KeySwap]\nkey = VK_1\n');
    await tester.runAsync(() => temp.writeOrigin(modName, origin));
    return ModInfo(id: modName, name: modName, characterId: 'ellen', isActive: false, origin: origin);
  }

  /// What the flow answered, once it has: the fetch's answer, or the write's outcome.
  Object? outcome;

  /// Whether the window the button is on is open; closing it unmounts the context the flow was given.
  late ValueNotifier<bool> window;

  /// Presses a button that runs [action] on the app's own window.
  Future<void> startWith(WidgetTester tester, Future<void> Function(BuildContext context, WidgetRef ref) action,
      {List<Override> extra = const []}) async {
    window = ValueNotifier(true);
    addTearDown(window.dispose);
    container = testContainer(overrides: [
      ...service.overrides,
      ...extra,
      downloadServiceProvider.overrideWith(
        (ref) => DownloadService(
          transport: transport,
          directory: Directory(p.join(temp.root.path, 'downloads')),
          progressInterval: const Duration(milliseconds: 10),
          freeSpace: (_) async => 1 << 40,
        ),
      ),
    ]);
    addTearDown(container.dispose);
    await pumpLocalized(
      tester,
      ValueListenableBuilder<bool>(
        valueListenable: window,
        builder: (context, open, _) => !open
            ? const SizedBox()
            : Consumer(
                builder: (context, ref, _) => ElevatedButton(
                  onPressed: () => action(context, ref),
                  child: const Text('install'),
                ),
              ),
      ),
      container: container,
    );
    expectBuilt(ElevatedButton);
    // The download's progress window spins until the flow asks, so the frames are pumped by hand.
    await tester.runAsync(() => tester.tap(find.text('install')));
  }

  /// Presses a button that fetches and writes [file] as [mod]'s base, as an install does.
  Future<void> start(WidgetTester tester, ModInfo mod, GbFile file) {
    outcome = null;
    return startWith(tester, (context, ref) async {
      outcome = await fetchThenWriteNamedBase(context, ref, mod: mod, remoteModId: 100, file: file, patchFiles: const []);
    });
  }

  Future<void> pumpUntil(WidgetTester tester, bool Function() done, {String reason = 'it never happened'}) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(done(), isTrue, reason: reason);
  }

  Future<void> press(WidgetTester tester, Finder button) => tester.runAsync(() => tester.tap(button));

  bool ended() => outcome != null;

  group('the archive is locked', () {
    final sevenZip = () {
      try {
        final found = Process.runSync('which', ['7z']);
        return found.exitCode == 0 ? found.stdout.toString().trim() : null;
      } catch (_) {
        return null;
      }
    }();
    final skip = sevenZip == null ? '7z not installed' : null;

    Future<GbFile> locked(WidgetTester tester) async {
      late List<int> bytes;
      await tester.runAsync(() async {
        final src = Directory(p.join(temp.root.path, 'src', modName))..createSync(recursive: true);
        File(p.join(src.path, 'Ellen.ini')).writeAsStringSync(ini);
        final zip = p.join(temp.root.path, 'locked.zip');
        final made = await Process.run(sevenZip!, ['a', '-tzip', '-pSECRET', zip, modName], workingDirectory: src.parent.path);
        expect(made.exitCode, 0, reason: '${made.stderr}');
        bytes = File(zip).readAsBytesSync();
      });
      return serveBytes(5, bytes);
    }

    Future<void> answer(WidgetTester tester, String password) async {
      await tester.enterText(find.byType(TextField), password);
      await tester.pump();
      await press(tester, find.widgetWithText(FilledButton, 'Install'));
    }

    testWidgets('a wrong password is asked for again, and the right one writes the base', (tester) async {
      final mod = await installed(tester, ingest: const ModIngest(folders: [modName]));
      final file = await locked(tester);

      await start(tester, mod, file);
      await pumpUntil(tester, () => find.byType(TextField).evaluate().isNotEmpty, reason: 'no password window');
      expect(find.text(wrongPassword), findsNothing, reason: 'nothing was tried yet');

      await answer(tester, 'wrong');
      await pumpUntil(tester, () => find.text(wrongPassword).evaluate().isNotEmpty, reason: 'the wrong password was not told');
      expect(ended(), isFalse, reason: 'the write waits for another try');
      expect(temp.read(modName, 'Ellen.ini'), '[KeySwap]\nkey = VK_1\n');

      await answer(tester, 'SECRET');
      await pumpUntil(tester, ended);
      expect(outcome, isA<NamedBaseWritten>());
      expect(temp.read(modName, 'Ellen.ini'), ini);
    }, skip: skip != null);

    testWidgets("Don't install ends the write and deletes the archive", (tester) async {
      final mod = await installed(tester, ingest: const ModIngest(folders: [modName]));
      final file = await locked(tester);

      await start(tester, mod, file);
      await pumpUntil(tester, () => find.byType(TextField).evaluate().isNotEmpty, reason: 'no password window');
      expect(archivesLeft(), isNotEmpty, reason: 'the archive is there until the write is done with it');

      await press(tester, find.text("Don't install"));
      await pumpUntil(tester, ended);

      expect(outcome, isA<BaseFetchDeclined>());
      expect(archivesLeft(), isEmpty);
      expect(temp.read(modName, 'Ellen.ini'), '[KeySwap]\nkey = VK_1\n');
      expect(container.read(downloadQueueProvider), isEmpty, reason: 'declined leaves the list');
    }, skip: skip != null);

    testWidgets('Open mod page ends the write, deletes the archive and opens the mod in Browse', (tester) async {
      final mod = await installed(tester, ingest: const ModIngest(folders: [modName]));
      final file = await locked(tester);

      await start(tester, mod, file);
      await pumpUntil(tester, () => find.text('Open mod page').evaluate().isNotEmpty, reason: 'no password window');

      await press(tester, find.text('Open mod page'));
      await pumpUntil(tester, ended);
      await tester.pumpAndSettle();

      expect(outcome, isA<BaseFetchDeclined>());
      expect(archivesLeft(), isEmpty);
      expect(container.read(destinationProvider), AppDestination.browse);
      expect(container.read(marketplaceOpenModProvider), 100);
      expect(temp.read(modName, 'Ellen.ini'), '[KeySwap]\nkey = VK_1\n');
    }, skip: skip != null);

    testWidgets('a window gone before the password is asked is a failed fetch, not a declined password', (tester) async {
      final mod = await installed(tester, ingest: const ModIngest(folders: [modName]));
      await locked(tester);
      // The locked archive's bytes, held back until the window is gone.
      late List<int> body;
      await tester.runAsync(() async => body = File(p.join(temp.root.path, 'locked.zip')).readAsBytesSync());
      final stream = StreamController<List<int>>();
      addTearDown(stream.close);
      final url = Uri.parse('https://gamebanana.com/dl/8');
      transport.enqueueControlled(url, stream, contentLength: body.length);
      final file = GbFile(idRow: 8, file: 'ellen8.zip', filesize: body.length, downloadUrl: '$url');

      BaseFetch? fetched;
      await startWith(tester, (context, ref) async {
        fetched = await fetchNamedBase(context, ref, mod: mod, remoteModId: 100, file: file, patchFiles: const []);
      });
      await pumpUntil(tester, () => find.text('Cancel download').evaluate().isNotEmpty, reason: 'no wait window');
      window.value = false;
      await tester.pump();
      await tester.runAsync(() async {
        stream.add(body);
        await stream.close();
      });
      await pumpUntil(tester, () => fetched != null);

      const title = 'Stopped before installing the mod it patches';
      expect(fetched, isA<BaseFetchFailed>().having((f) => f.title, 'title', title));
      expect(find.byType(TextField), findsNothing, reason: 'no password was asked');
      expect(container.read(notificationsProvider).single.title, title);
      expect(container.read(downloadQueueProvider).single.state, DownloadJobState.failed);
      expect(archivesLeft(), isEmpty);
    }, skip: skip != null);
  });

  group('the archive has two folders and the mod records none', () {
    Map<String, String> twoFolders() => {'Ellen/Ellen.ini': ini, 'Ellen previews/preview.png': 'png'};

    testWidgets('the picker ticks nothing, names the folder like the mod as a hint, and the pick is the layout that is written',
        (tester) async {
      final mod = await installed(tester);
      final file = serve(2, twoFolders());

      await start(tester, mod, file);
      await pumpUntil(tester, () => find.text('Pick what to install').evaluate().isNotEmpty, reason: 'no folders question');
      bool ticked(String folder) => tester
          .widget<ChoiceCheck>(find.descendant(of: find.widgetWithText(InkWell, '$folder/'), matching: find.byType(ChoiceCheck)))
          .ticked;
      expect(ticked('Ellen'), isFalse, reason: 'a guess never ticks');
      expect(ticked('Ellen previews'), isFalse);
      expect(find.text('Same name as your folder'), findsOneWidget);
      expect(find.text('Looks like preview images'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Update Ellen')).onPressed, isNull);
      expect(unpacksLeft(), hasLength(1), reason: 'one unpack is waiting on the answer');

      expect(find.text('Ellen/'), findsNWidgets(2), reason: 'what the mod has now, and the folder of the archive');
      await tester.tap(find.text('Ellen/').last);
      await tester.pump();
      expect(ticked('Ellen'), isTrue);
      await press(tester, find.widgetWithText(FilledButton, 'Update Ellen'));
      await pumpUntil(tester, ended);

      expect(outcome, isA<NamedBaseWritten>());
      expect(find.byType(Dialog), findsNothing, reason: 'no window reports the write');
      expect(container.read(downloadQueueProvider).single.outcome, JobOutcome.baseInstalled);
      expect(temp.read(modName, 'Ellen.ini'), ini);
      expect(temp.has(modName, 'preview.png'), isFalse, reason: 'only the picked folder is written');
      expect(temp.originOf(modName)?.ingest?.folders, [modName], reason: 'the layout the second preview used is recorded');
      expect(unpacksLeft(), isEmpty, reason: 'the answer did not unpack again, so one unpack was cleaned up');
    });

    testWidgets('the window names the file as it was asked for, not as a name collision saved it', (tester) async {
      final mod = await installed(tester);
      await tester.runAsync(() async {
        final downloads = Directory(p.join(temp.root.path, 'downloads'))..createSync(recursive: true);
        File(p.join(downloads.path, 'ellen2.zip')).writeAsStringSync('an older download of the same name');
      });
      final file = serve(2, twoFolders());

      await start(tester, mod, file);
      await pumpUntil(tester, () => find.text('Pick what to install').evaluate().isNotEmpty, reason: 'no folders question');
      expect(archivesLeft().where((name) => name != 'ellen2.zip'), isNotEmpty, reason: 'the download was saved under another name');
      expect(find.textContaining('ellen2.zip', findRichText: true), findsOneWidget);
      expect(find.textContaining('(1)', findRichText: true), findsNothing);

      await press(tester, find.text('Skip this update'));
      await pumpUntil(tester, ended);
    });

    testWidgets('a pick the second preview follows is the pick, not the folder named like the mod', (tester) async {
      final mod = await installed(tester);
      final file = serve(2, {'Ellen/Ellen.ini': '[Other]\n', 'Ellen alt/Ellen.ini': ini});

      await start(tester, mod, file);
      await pumpUntil(tester, () => find.text('Pick what to install').evaluate().isNotEmpty, reason: 'no folders question');
      await tester.tap(find.text('Ellen alt/'));
      await tester.pump();
      await press(tester, find.widgetWithText(FilledButton, 'Update Ellen'));
      await pumpUntil(tester, ended);

      expect(outcome, isA<NamedBaseWritten>());
      expect(temp.read(modName, 'Ellen.ini'), ini, reason: 'the folder the user ticked is the one written');
      expect(temp.originOf(modName)?.ingest?.folders, ['Ellen alt']);
      expect(unpacksLeft(), isEmpty);
    });

    testWidgets('cancelling the question declines, writes nothing and cleans up the unpack and the archive', (tester) async {
      final mod = await installed(tester);
      final file = serve(2, twoFolders());

      await start(tester, mod, file);
      await pumpUntil(tester, () => find.text('Pick what to install').evaluate().isNotEmpty, reason: 'no folders question');
      expect(archivesLeft(), isNotEmpty);

      await press(tester, find.text('Skip this update'));
      await pumpUntil(tester, ended);

      expect(outcome, isA<BaseFetchDeclined>());
      expect(temp.read(modName, 'Ellen.ini'), '[KeySwap]\nkey = VK_1\n');
      expect(temp.snapshotsOf(modName), isEmpty);
      expect(unpacksLeft(), isEmpty);
      expect(archivesLeft(), isEmpty);
      expect(container.read(downloadQueueProvider), isEmpty, reason: 'declined leaves the list');
    });
  });

  group('the fetch apart from the write', () {
    /// What the fetch came to, once it has.
    BaseFetch? fetched;

    /// What the window the fetch ran from speaks with, for the write after it.
    late AppLocalizations loc;
    late NotificationCenter notify;

    Future<void> fetch(WidgetTester tester, ModInfo mod, GbFile file, {List<Override> extra = const []}) {
      fetched = null;
      return startWith(tester, (context, ref) async {
        loc = context.loc;
        notify = context.notify;
        fetched = await fetchNamedBase(context, ref, mod: mod, remoteModId: 100, file: file, patchFiles: const []);
      }, extra: extra);
    }

    bool rowInProgress() => container.read(downloadQueueProvider).any((job) => job.state == DownloadJobState.updating);

    testWidgets('a folders question declined is a declined fetch, its row off the list, its unpack and archive gone',
        (tester) async {
      final mod = await installed(tester);
      await fetch(tester, mod, serve(2, {'Ellen/Ellen.ini': ini, 'Ellen previews/preview.png': 'png'}));
      await pumpUntil(tester, () => find.text('Pick what to install').evaluate().isNotEmpty, reason: 'no folders question');

      await press(tester, find.text('Skip this update'));
      await pumpUntil(tester, () => fetched != null);

      expect(fetched, isA<BaseFetchDeclined>());
      expect(container.read(downloadQueueProvider), isEmpty);
      expect(unpacksLeft(), isEmpty);
      expect(archivesLeft(), isEmpty);
    });

    testWidgets('a fetched base nobody writes, once ended, leaves no row in progress and nothing on disk', (tester) async {
      final mod = await installed(tester);
      await fetch(tester, mod, serve(2, {'Ellen/Ellen.ini': ini}));
      await pumpUntil(tester, () => fetched != null);

      final base = fetched! as FetchedBase;
      expect(rowInProgress(), isTrue, reason: 'the row stays in progress until the fetch is ended');
      expect(unpacksLeft(), hasLength(1));
      expect(find.byType(Dialog), findsNothing, reason: 'the wait window is down once the fetch hands back');

      await tester.runAsync(() => base.end(const UpdateDeclined()));
      expect(rowInProgress(), isFalse);
      expect(container.read(downloadQueueProvider), isEmpty, reason: 'declined leaves the list');
      expect(unpacksLeft(), isEmpty);
      expect(archivesLeft(), isEmpty);
      expect(temp.read(modName, 'Ellen.ini'), '[KeySwap]\nkey = VK_1\n');
    });

    testWidgets('a write whose layout cannot proceed is refused with the folder untouched, not a thrown error',
        (tester) async {
      final mod = await installed(tester);
      await fetch(tester, mod, serve(2, {'Ellen/Ellen.ini': ini, 'Ellen previews/preview.png': 'png'}));
      await pumpUntil(tester, () => find.text('Pick what to install').evaluate().isNotEmpty, reason: 'no folders question');
      await tester.tap(find.text('Ellen/').last);
      await tester.pump();
      await press(tester, find.widgetWithText(FilledButton, 'Update Ellen'));
      await pumpUntil(tester, () => fetched != null);
      final base = fetched! as FetchedBase;
      // The same unpack previewed with a pick none of its folders answers: a layout of two folders that names neither.
      late PreparedFolders unplaceable;
      await tester.runAsync(() async {
        unplaceable = await prepareUpdate(
          container,
          base.ready.request,
          foldersAnswer: FoldersAnswer(unpacked: base.ready.unpacked, folders: const ['Gone']),
        ) as PreparedFolders;
      });
      expect(unplaceable.primary.preview.layout.problem, UpdateLayoutProblem.layoutChanged);
      expect(unplaceable.primary.canProceed, isFalse);

      NamedBaseOutcome? written;
      await tester.runAsync(() async {
        written = await writeFetchedBase(container, loc, notify, base.withReady(unplaceable));
      });

      expect(written, isA<NamedBaseRefused>());
      expect(temp.read(modName, 'Ellen.ini'), '[KeySwap]\nkey = VK_1\n');
      expect(temp.snapshotsOf(modName), isEmpty, reason: 'refused before the snapshot');
      final card = container.read(notificationsProvider).single;
      expect(card.kind, NotificationKind.error);
      expect(card.body, isNot(contains('ArgumentError')));
      expect(container.read(downloadQueueProvider).single.state, DownloadJobState.failed);
      expect(unpacksLeft(), isEmpty);
    });

    testWidgets('a write that throws after the copy reads the library again', (tester) async {
      final mod = await installed(tester);
      var builds = 0;
      await fetch(tester, mod, serve(2, {'Ellen/Ellen.ini': ini}),
          extra: [libraryProvider.overrideWith(() => _CountedLibrary(() => builds++))]);
      await pumpUntil(tester, () => fetched != null);
      container.read(libraryProvider);
      expect(builds, 1);
      service.originWriteError = StateError('the record write threw');

      NamedBaseOutcome? written;
      await tester.runAsync(() async {
        written = await writeFetchedBase(container, loc, notify, fetched! as FetchedBase);
      });

      expect(written, isA<NamedBaseFailed>().having((f) => f.filesMoved, 'filesMoved', isTrue));
      expect(temp.read(modName, 'Ellen.ini'), ini, reason: 'the files landed before the record threw');
      container.read(libraryProvider);
      expect(builds, 2, reason: 'the folder differs, so the library is read again');
    });

    testWidgets('a mod left broken has Restore on its card', (tester) async {
      final mod = await installed(tester);
      await fetch(tester, mod, serve(2, {'Ellen/Ellen.ini': ini, 'Ellen/Body.dds': 'body'}), extra: [
        libraryOf([mod]),
        snapshotServiceProvider.overrideWithValue(BreakingSnapshots(temp.snapshots.rootPath)),
      ]);
      await pumpUntil(tester, () => fetched != null);
      container.read(libraryProvider);

      await tester.runAsync(() => writeFetchedBase(container, loc, notify, fetched! as FetchedBase));

      final card = container.read(notificationsProvider).singleWhere((n) => n.kind == NotificationKind.error);
      expect(card.title, '“$modName” is broken and turned off');
      expect([for (final a in card.actions) a.label], contains('Restore'));
    });

    testWidgets('a copy that breaks puts the folder back and says how to fix it',
        (tester) async {
      final mod = await installed(tester);
      var builds = 0;
      await fetch(tester, mod, serve(2, {'Ellen/Ellen.ini': ini, 'Ellen/Body.dds': 'body'}),
          extra: [libraryProvider.overrideWith(() => _CountedLibrary(() => builds++))]);
      await pumpUntil(tester, () => fetched != null);
      container.read(libraryProvider);
      expect(builds, 1);
      final base = fetched! as FetchedBase;
      // A file of the unpack the copy can't read.
      final unreadable = File(p.join(base.ready.primary.preview.sources.values.single, 'Body.dds'));
      await tester.runAsync(() => Process.run('chmod', ['000', unreadable.path]));
      addTearDown(() => Process.runSync('chmod', ['644', unreadable.path]));

      NamedBaseOutcome? written;
      await tester.runAsync(() async {
        written = await writeFetchedBase(container, loc, notify, base);
      });

      expect(
        written,
        isA<NamedBaseFailed>()
            .having((f) => f.failure, 'failure', UpdateApplyFailure.rolledBack)
            .having((f) => f.filesMoved, 'filesMoved', isFalse),
      );
      final card = container.read(notificationsProvider).single;
      expect(card.title, 'Nothing was changed');
      expect(card.actions.map((a) => a.label), ['How to fix it']);
    });

    testWidgets("the user's Cancel in the wait window is a declined fetch", (tester) async {
      final mod = await installed(tester);
      final stream = StreamController<List<int>>();
      addTearDown(stream.close);
      final url = Uri.parse('https://gamebanana.com/dl/6');
      transport.enqueueControlled(url, stream, contentLength: 100);

      await fetch(tester, mod, GbFile(idRow: 6, file: 'ellen6.zip', filesize: 100, downloadUrl: '$url'));
      await pumpUntil(tester, () => find.text('Cancel download').evaluate().isNotEmpty, reason: 'no wait window');
      await press(tester, find.text('Cancel download'));
      await pumpUntil(tester, () => fetched != null);

      expect(fetched, isA<BaseFetchDeclined>());
      expect(container.read(notificationsProvider), isEmpty, reason: 'the user ended it, so nothing is said');
    });

    testWidgets('a file another download is fetching is a failed fetch, not a declined one', (tester) async {
      final mod = await installed(tester);
      // Never closed: the other download may be cancelled before it reads it, and closing a stream nobody listened to
      // waits forever.
      final url = Uri.parse('https://gamebanana.com/dl/6');
      transport.enqueueControlled(url, StreamController<List<int>>(), contentLength: 100);
      final file = GbFile(idRow: 6, file: 'ellen6.zip', filesize: 100, downloadUrl: '$url');

      fetched = null;
      await startWith(tester, (context, ref) async {
        ref.read(downloadQueueProvider.notifier).enqueue(file: file, subject: 'Elsewhere', intent: DownloadIntent.keepArchive);
        fetched = await fetchNamedBase(context, ref, mod: mod, remoteModId: 100, file: file, patchFiles: const []);
      });
      await pumpUntil(tester, () => fetched != null);

      expect(fetched, isA<BaseFetchFailed>().having((f) => f.title, 'title', 'Already downloading'));
      expect(container.read(downloadQueueProvider).single.subject, 'Elsewhere', reason: 'the job in flight is left alone');
      unawaited(container.read(downloadQueueProvider.notifier).cancel(container.read(downloadQueueProvider).single.seq));
      await pumpUntil(tester, () => container.read(downloadQueueProvider).isEmpty, reason: 'the other download never ended');
    });

    testWidgets('a window gone before the folders question is a failed fetch, with its row failed and nothing left',
        (tester) async {
      final mod = await installed(tester);
      // The fetch waits here, after its download and unpacking and before the question, until the window is gone.
      service.holdLookup = Completer<void>();
      await fetch(tester, mod, serve(2, {'Ellen/Ellen.ini': ini, 'Ellen previews/preview.png': 'png'}));
      await pumpUntil(tester, rowInProgress, reason: 'the download never landed');

      window.value = false;
      await tester.pump();
      service.holdLookup!.complete();
      await pumpUntil(tester, () => fetched != null);

      const title = 'Stopped before installing the mod it patches';
      expect(fetched, isA<BaseFetchFailed>().having((f) => f.title, 'title', title));
      final card = container.read(notificationsProvider).single;
      expect(card.title, title);
      expect(card.body, modName);
      expect(container.read(downloadQueueProvider).single.state, DownloadJobState.failed);
      expect(find.text('Pick what to install'), findsNothing, reason: 'nothing was asked');
      expect(unpacksLeft(), isEmpty);
      expect(archivesLeft(), isEmpty);
      expect(temp.read(modName, 'Ellen.ini'), '[KeySwap]\nkey = VK_1\n');
    });
  });
}

/// A library that counts its builds, so a read after an invalidate shows it was invalidated.
class _CountedLibrary extends LibraryNotifier {
  _CountedLibrary(this.onBuild);

  final void Function() onBuild;

  @override
  FutureOr<List<ModInfo>> build() {
    onBuild();
    return const <ModInfo>[];
  }
}

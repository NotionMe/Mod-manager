import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/gamebanana/gb_file.dart';
import 'package:mod_manager_flutter/models/mod_ingest.dart';
import 'package:mod_manager_flutter/models/mod_origin.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/screens/dialogs/named_base_flow.dart';
import 'package:mod_manager_flutter/services/download/download_job.dart';
import 'package:mod_manager_flutter/services/download/download_queue.dart';
import 'package:mod_manager_flutter/services/download/download_service.dart';
import 'package:mod_manager_flutter/utils/marketplace_providers.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/fake_download_transport.dart';
import 'support/localized_harness.dart';
import 'support/origin_shorthand.dart';
import 'support/recording_service.dart';
import 'support/temp_library.dart';
import 'support/named_base_write.dart';
import 'support/test_container.dart';

/// The download of the base a dropped patch names stays on the panel until its write ends, and every way the write
/// ends ends it: Finished as the base installed, failed with its own headline, or off the list when declined
/// (`docs/downloads.md` §13).
void main() {
  const modName = 'Ellen';

  late TempLibrary temp;
  late RecordingService service;
  late FakeDownloadTransport transport;
  late ProviderContainer container;

  /// Every state the job passed through, by step.
  late List<(DownloadJobState, UpdateStep?)> seen;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_named_base_row_');
    service = RecordingService(temp);
    transport = FakeDownloadTransport();
    seen = [];
  });

  GbFile serveBytes(int fileId, List<int> body) {
    final url = Uri.parse('https://gamebanana.com/dl/$fileId');
    transport.enqueue(url, body: body);
    return GbFile(idRow: fileId, file: 'ellen$fileId.zip', filesize: body.length, downloadUrl: '$url');
  }

  /// Serves a zip of [files] as file [fileId] of the mod's page.
  GbFile serve(int fileId, Map<String, String> files) {
    final archive = Archive();
    for (final entry in files.entries) {
      final bytes = utf8.encode(entry.value);
      archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
    }
    return serveBytes(fileId, ZipEncoder().encode(archive));
  }

  Future<ModInfo> installed(WidgetTester tester, ModOrigin origin) async {
    temp.write(modName, 'Ellen.ini', '[KeySwap]\nkey = VK_1\n');
    await tester.runAsync(() => temp.writeOrigin(modName, origin));
    return ModInfo(id: modName, name: modName, characterId: 'ellen', isActive: false, origin: origin);
  }

  ModOrigin tracked() => originFixture(
        modId: 100,
        modIdConfidence: OriginConfidence.exact,
        fileId: 1,
        versionConfidence: OriginConfidence.exact,
        ingest: const ModIngest(folders: [modName]),
      );

  /// Presses a button running [flow], and pumps until it ends or [until] says to stop. [closeWhen] says when the
  /// window the flow runs on closes, and [afterClose] runs a pump later.
  Future<Object?> run(
    WidgetTester tester,
    Future<Object> Function(BuildContext context, WidgetRef ref) flow, {
    bool Function()? until,
    bool Function()? closeWhen,
    void Function()? afterClose,
  }) async {
    Object? changed;
    final window = ValueNotifier(true);
    addTearDown(window.dispose);
    container = testContainer(overrides: [
      ...service.overrides,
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
    container.listen(downloadQueueProvider, (_, jobs) {
      for (final job in jobs) {
        final step = (job.state, job.updateStep);
        if (seen.isEmpty || seen.last != step) seen.add(step);
      }
    });
    await pumpLocalized(
      tester,
      ValueListenableBuilder<bool>(
        valueListenable: window,
        builder: (context, open, _) => !open
            ? const SizedBox()
            : Consumer(
                builder: (context, ref, _) => ElevatedButton(
                  onPressed: () async => changed = await flow(context, ref),
                  child: const Text('install'),
                ),
              ),
      ),
      container: container,
    );
    expectBuilt(ElevatedButton);

    // The download's progress window spins until the flow ends, so the frames are pumped by hand.
    await tester.runAsync(() => tester.tap(find.text('install')));
    var closed = false;
    var afterRan = false;
    bool done() {
      if (closed) {
        if (!afterRan) afterClose?.call();
        afterRan = true;
      } else if (closeWhen?.call() ?? false) {
        closed = true;
        window.value = false;
      }
      return changed != null || (until?.call() ?? false);
    }

    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(done(), isTrue, reason: 'the flow never ended');
    return changed;
  }

  Future<Object> named(BuildContext context, WidgetRef ref, ModInfo mod, GbFile file) =>
      fetchThenWriteNamedBase(context, ref, mod: mod, remoteModId: 100, file: file, patchFiles: const []);

  List<DownloadJob> jobs() => container.read(downloadQueueProvider);

  bool finished() => jobs().any((j) => j.state == DownloadJobState.done);

  testWidgets('a written base is Finished as the base installed, after unpacking and writing on the panel',
      (tester) async {
    final mod = await installed(tester, tracked());
    final file = serve(2, {'Ellen/Ellen.ini': '[KeySwap]\nkey = VK_2\n'});

    final changed = await run(tester, (context, ref) => named(context, ref, mod, file));

    expect(changed, isA<NamedBaseWritten>());
    final job = jobs().single;
    expect(job.state, DownloadJobState.done);
    expect(job.outcome, JobOutcome.baseInstalled);
    expect(job.filedUnder, 'ellen');
    expect(seen, containsAllInOrder([
      (DownloadJobState.updating, UpdateStep.unpacking),
      (DownloadJobState.updating, UpdateStep.writing),
      (DownloadJobState.done, UpdateStep.writing),
    ]));
    expect(find.byType(Dialog), findsNothing, reason: 'no window reports the write');
  });

  testWidgets('a write that fails ends the row as a failure with the update headline, offering no retry',
      (tester) async {
    final mod = await installed(tester, tracked());
    final file = serve(2, {'Ellen/Ellen.ini': '[KeySwap]\nkey = VK_2\n'});
    service.originWriteError = StateError('the record write threw');

    final changed = await run(tester, (context, ref) => named(context, ref, mod, file));

    expect(changed, isA<NamedBaseFailed>());
    final job = jobs().single;
    expect(job.state, DownloadJobState.failed);
    expect(job.error, isA<InstallFailure>());
    expect('${job.error}', 'The update failed');
  });

  testWidgets('an archive that will not unpack ends the row as a failure', (tester) async {
    final mod = await installed(tester, tracked());
    final file = serveBytes(2, List<int>.generate(300, (i) => (i * 7) % 256));

    final changed = await run(tester, (context, ref) => named(context, ref, mod, file));

    expect(changed, isA<BaseFetchFailed>());
    expect(jobs().single.state, DownloadJobState.failed);
  });

  testWidgets('a cancelled transfer and a failed one both end with nothing written', (tester) async {
    final mod = await installed(tester, tracked());
    final stream = StreamController<List<int>>();
    addTearDown(stream.close);
    final url = Uri.parse('https://gamebanana.com/dl/6');
    transport.enqueueControlled(url, stream, contentLength: 100);
    final held = GbFile(idRow: 6, file: 'ellen6.zip', filesize: 100, downloadUrl: '$url');

    final outcomes = <Object>[];
    await run(
      tester,
      (context, ref) async {
        final result = await named(context, ref, mod, held);
        outcomes.add(result);
        return result;
      },
      until: () => find.text('Cancel download').evaluate().isNotEmpty,
    );
    await tester.runAsync(() => tester.tap(find.text('Cancel download')));
    for (var i = 0; i < 40 && outcomes.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(outcomes, [isA<BaseFetchDeclined>()]);
    expect(jobs(), isEmpty, reason: 'a cancel leaves the list');

    final broken = Uri.parse('https://gamebanana.com/dl/7');
    transport.enqueueError(broken, const SocketException('no route'));
    final failed = await run(
      tester,
      (context, ref) => named(context, ref, mod, GbFile(idRow: 7, file: 'ellen7.zip', filesize: 10, downloadUrl: '$broken')),
    );
    expect(failed, isA<BaseFetchFailed>());
    expect(temp.read(modName, 'Ellen.ini'), '[KeySwap]\nkey = VK_1\n');
  });

  testWidgets('a base whose window closed while it was being prepared still writes, and says so', (tester) async {
    final mod = await installed(tester, tracked());
    final file = serve(2, {'Ellen/Ellen.ini': '[KeySwap]\nkey = VK_2\n'});
    // The flow waits here, after its download and unpacking, until the window it started from is gone.
    service.holdLookup = Completer<void>();

    await run(
      tester,
      (context, ref) => named(context, ref, mod, file),
      closeWhen: () => jobs().any((j) => j.state == DownloadJobState.updating),
      afterClose: () => service.holdLookup!.complete(),
      until: finished,
    );

    expect(find.byType(ElevatedButton), findsNothing, reason: 'the window the flow started from is gone');
    expect(jobs().single.state, DownloadJobState.done, reason: 'the write landed, so the row is not a failure');
    expect(jobs().single.outcome, JobOutcome.baseInstalled);
    expect(temp.read(modName, 'Ellen.ini'), '[KeySwap]\nkey = VK_2\n');
  });

  testWidgets("Open mod page in the password dialog closes the windows over the pages and opens it in Browse",
      (tester) async {
    final mod = await installed(tester, tracked());
    late List<int> locked;
    await tester.runAsync(() async {
      final src = Directory(p.join(temp.root.path, 'src', modName))..createSync(recursive: true);
      File(p.join(src.path, 'Ellen.ini')).writeAsStringSync('[KeySwap]\nkey = VK_2\n');
      final zip = p.join(temp.root.path, 'locked.zip');
      final made = await Process.run(_sevenZip!, ['a', '-tzip', '-pSECRET', zip, modName], workingDirectory: src.parent.path);
      expect(made.exitCode, 0, reason: '${made.stderr}');
      locked = File(zip).readAsBytesSync();
    });
    final file = serveBytes(5, locked);

    await run(
      tester,
      // Started from a window of its own, as an install's finish is.
      (context, ref) {
        final done = Completer<Object>();
        showDialog<void>(
          context: context,
          builder: (_) => _InstallWindow(
            flow: (context, ref) => named(context, ref, mod, file),
            done: done,
          ),
        );
        return done.future;
      },
      until: () => find.text('Open mod page').evaluate().isNotEmpty,
    );
    expect(find.text('Install window'), findsOneWidget);

    await tester.runAsync(() => tester.tap(find.text('Open mod page')));
    for (var i = 0; i < 40 && jobs().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(jobs(), isEmpty, reason: 'the write ended');
    expect(find.text('Install window'), findsNothing, reason: 'the page opens in Browse, not under the window');
    expect(find.byType(AlertDialog), findsNothing);
    expect(container.read(downloadsPanelCloseRequestProvider), 1);
    expect(container.read(destinationProvider), AppDestination.browse);
    expect(container.read(marketplaceOpenModProvider), 100);
  }, skip: _writesZip ? false : true);
}

/// Path to a 7-Zip binary, or null when none is installed.
final String? _sevenZip = () {
  for (final candidate in ['7z', '7za']) {
    try {
      final which = Process.runSync('which', [candidate]);
      if (which.exitCode == 0 && which.stdout.toString().trim().isNotEmpty) return which.stdout.toString().trim();
    } catch (_) {
      // `which` missing (Windows); the test skips.
    }
  }
  return null;
}();

/// Whether a 7-Zip that writes encrypted zips is installed (`7zr` writes none).
final bool _writesZip = _sevenZip != null;

/// A window the named base is fetched from, as an install's finish has: the flow runs on this window's context.
class _InstallWindow extends ConsumerStatefulWidget {
  const _InstallWindow({required this.flow, required this.done});

  final Future<Object> Function(BuildContext context, WidgetRef ref) flow;
  final Completer<Object> done;

  @override
  ConsumerState<_InstallWindow> createState() => _InstallWindowState();
}

class _InstallWindowState extends ConsumerState<_InstallWindow> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async => widget.done.complete(await widget.flow(context, ref)));
  }

  @override
  Widget build(BuildContext context) => const AlertDialog(content: Text('Install window'));
}

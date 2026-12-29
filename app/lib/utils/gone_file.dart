import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/bulk_update_check.dart';
import '../services/download/download_job.dart';
import '../services/update_check_run.dart';
import 'marketplace_providers.dart';
import 'state_providers.dart';

/// Reads the mod page of [job] again after GameBanana answered that its file is gone, so the next Install or Update is
/// offered what the page has now. The page Browse holds goes, and the mods an update was for are checked again.
///
/// Their verdicts stay until the new ones are in: a check that fails would otherwise take the update off the lists.
Future<void> rereadGoneFilePage(BuildContext context, WidgetRef ref, DownloadJob job) async {
  final client = ref.read(gameBananaClientProvider)..clearCache();
  if (job.mod?.idRow case final page?) ref.invalidate(modProfileProvider(page));

  final folders = job.update?.folders ?? const <String>{};
  final plan = planBulkUpdateCheck([for (final mod in ref.read(modsProvider)) if (folders.contains(mod.id)) mod]);
  if (!plan.hasWork) return;
  final container = ProviderScope.containerOf(context, listen: false);
  final start = updateCheckStart(container);
  final outcome = await runLibraryUpdateCheck(plan: plan, client: client);
  if (!context.mounted) return;
  final checks = ref.read(modUpdateChecksProvider.notifier);
  checks.state = mergedChecks(checks.state, outcome, keep: changedDuringCheck(container, start));
  keepModPages(ref, outcome.records);
}

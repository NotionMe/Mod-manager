import 'package:material_ui/material_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../../services/origin_summary.dart';
import '../../../core/palette.dart';

/// The small shared pieces the resolve surfaces are built from.
///
/// They live here rather than on one dialog because **two screens ask the same questions**:
/// the folder's own identity, and the other download inside it.
/// A chip that means "on record" on one and something subtly different on the other is the drift this prevents.

/// A caveat, or, with [colour] overridden, an answer.
///
/// Amber by default because almost every use is a caveat. The one exception is
/// a banked-hash match, which is the answer rather than a warning about it.
Widget resolveNotice(
  BuildContext context,
  String message,
  IconData icon, {
  Color? colour,
}) {
  final palette = ZenithPalette.of(context);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    decoration: BoxDecoration(
      color: palette.card,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: palette.outline),
    ),
    child: Row(
      spacing: 10,
      children: [
        Icon(icon, size: 15, color: colour ?? palette.amber),
        Expanded(
          child: Text(
            message,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text2),
          ),
        ),
      ],
    ),
  );
}

/// What is on record about **which file**, in one line.
///
/// Shared rather than restated at each call site: the resolve dialog says this
/// about a folder's own download and the install prompt says it about the other
/// one, and two phrasings for "the file you chose" would be two claims.
///
/// The recorded version string leads when there is one, since it is the fact the reader came for,
/// with how we know it after.
String describeRecordedFile(AppLocalizations loc, OriginSummary summary) {
  final how = switch (summary.version) {
    VersionSummary.downloaded => loc.t('mods.resolve.tracked_file_downloaded'),
    // A matching key, never an integrity claim: the same phrasing the file list and the duplicate-archive prompt use.
    VersionSummary.checksumMatched => loc.t('mods.resolve.tracked_file_hash'),
    VersionSummary.chosen => loc.t('mods.resolve.tracked_file_chosen'),
    VersionSummary.guessed => loc.t('mods.resolve.tracked_file_guessed'),
    VersionSummary.dateOnly => loc.t(
        'mods.resolve.tracked_file_date_only',
        // Straight from the block, not recomputed: a stored baseline is clamped
        // to the mod's creation date, so a value derived here could quote a
        // cutoff that is not the one in force.
        params: {
          'date':
              summary.baseline == null ? '?' : formatResolveDate(summary.baseline!),
        },
      ),
    VersionSummary.none => loc.t('mods.resolve.tracked_file_none'),
  };
  return summary.versionLabel == null
      ? how
      : '${summary.versionLabel} — $how';
}

String formatResolveDate(DateTime date) {
  final d = date.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

/// Human-readable sizes and durations for transfer progress.
///
/// Here rather than beside any one of the three surfaces that show a download —
/// the modal dialog, the downloads panel and the Working progress notification —
/// so none of them has to import from another's file.
library;

import '../l10n/app_localizations.dart';

/// Formats a byte count for display, e.g. `21.9 MB`.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[unit]}';
}

/// Formats a remaining time coarsely — a download with 8 minutes left does not
/// benefit from second-level precision, and a jittering countdown reads as
/// instability.
String formatDuration(AppLocalizations loc, Duration duration) {
  if (duration.inHours >= 1) {
    return loc.t(
      'common.duration.hours',
      params: {'hours': '${duration.inHours}', 'minutes': '${duration.inMinutes.remainder(60)}'},
    );
  }
  if (duration.inMinutes >= 1) {
    return loc.t('common.duration.minutes', params: {'minutes': '${duration.inMinutes}'});
  }
  return loc.t('common.duration.seconds', params: {'seconds': '${duration.inSeconds}'});
}

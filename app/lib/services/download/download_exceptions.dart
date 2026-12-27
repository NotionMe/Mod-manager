/// Failures the download service can raise.
///
/// Typed rather than a bare `Exception('HTTP 500')` because the call site
/// genuinely treats them differently: a cancellation is silent, a stall gets a
/// "try again" message, and a 404 does not.
///
/// These carry developer-facing text only. The UI maps them onto l10n keys.
library;

import '../space_shortfall.dart';

sealed class DownloadException implements Exception {
  const DownloadException(this.message);

  final String message;

  /// The error underneath, when one was raised below: the OS error behind a network or write failure.
  Object? get cause => null;

  /// The type, the message and the cause, which the log renders and the UI never shows: it maps the type onto l10n keys.
  @override
  String toString() {
    final cause = this.cause;
    return cause == null ? '$runtimeType: $message' : '$runtimeType: $message: $cause';
  }
}

/// The user pressed Cancel. Not an error — call sites should swallow it rather
/// than showing a failure message.
class DownloadCancelledException extends DownloadException {
  const DownloadCancelledException([super.message = 'Download cancelled']);
}

/// No bytes arrived for the stall window.
///
/// Note this is emphatically **not** "the download took too long": a legitimate
/// transfer over a degraded CDN node can run for 25 minutes and must be allowed
/// to. Only a complete absence of progress counts.
class DownloadStalledException extends DownloadException {
  const DownloadStalledException(super.message, {required this.stallTimeout});

  final Duration stallTimeout;
}

/// The server answered with a status we can't proceed from.
class DownloadHttpException extends DownloadException {
  const DownloadHttpException(
    super.message, {
    required this.statusCode,
  });

  final int statusCode;

  /// Whether the server no longer has the file, so asking again gets the same answer.
  bool get isGone => statusCode == 404 || statusCode == 410;

  /// Whether the server asked for fewer requests, so asking again helps only after a wait.
  bool get isRateLimited => statusCode == 429;
}

/// The request never produced a response: no connectivity, DNS, TLS, timeout.
class DownloadNetworkException extends DownloadException {
  const DownloadNetworkException(super.message, {this.cause});

  @override
  final Object? cause;
}

/// Writing to disk failed — permissions, or the volume filled up mid-transfer.
class DownloadWriteException extends DownloadException {
  const DownloadWriteException(super.message, {this.cause});

  @override
  final Object? cause;
}

/// A preflight check found less free space than the transfer needs.
///
/// **Both numbers are required, and that is the invariant that matters.** Dart
/// exposes no portable free space API, so the check is skipped wherever the
/// answer is unknown — which means a refusal can always say what it wanted and
/// what it found, and a caller never has to phrase "there may not be room".
class InsufficientSpaceException extends DownloadException {
  const InsufficientSpaceException(super.message, this.shortfall);

  /// What it needed counts everything in flight still to write, this transfer included.
  final SpaceShortfall shortfall;
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zenith/services/log/log_format.dart';
import 'package:zenith/services/log/log_level.dart';
import 'package:zenith/services/log/log_record.dart';
import 'package:zenith/services/log/log_sinks.dart';

/// The terminal of a test run: the warnings and errors a test logs, printed only when that test fails.
///
/// Many tests fail a download, a write or a request on purpose, and their lines on the terminal would bury the one failure worth reading.
/// A failing test still prints every line it logged, beside its failure.
class FailureLogSink extends LogSink {
  @override
  LogFormat get format => LogFormat.terminal;

  @override
  LogLevel get threshold => LogLevel.warning;

  @override
  void write(LogRecord record, String line) {
    try {
      printOnFailure(line);
    } on StateError {
      // Outside any test, such as a file's own set-up, there is no failure to attach the line to.
      stdout.writeln(line);
    }
  }
}

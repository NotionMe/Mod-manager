import '../../models/addon.dart';

/// How a job on an addon ended, for the page to say. The job asks nothing.
/// Of these it shows only [AddonNotOnReason.shaderFiles] itself.
sealed class AddonOutcome {
  const AddonOutcome();
}

class AddonDone extends AddonOutcome {
  const AddonDone({this.turnedOn});

  /// What turning it on after an install came to. Null after a job that doesn't switch.
  final AddonTurnedOn? turnedOn;
}

/// What turning an addon on after its install came to.
sealed class AddonTurnedOn {
  const AddonTurnedOn();
}

class AddonIsOn extends AddonTurnedOn {
  const AddonIsOn();
}

/// It was left off, since [other] is on and the two don't work together.
class AddonOffBecauseOf extends AddonTurnedOn {
  const AddonOffBecauseOf(this.other);

  final AddonId other;
}

/// It couldn't be turned on, so it is installed and off.
class AddonNotTurnedOn extends AddonTurnedOn {
  const AddonNotTurnedOn(this.reason);

  final AddonNotOnReason reason;
}

enum AddonNotOnReason {
  /// ZZMI's `Mods` has a real folder, not a link, with the addon's name.
  folderInTheWay,

  /// The library is on a network folder, which Windows links to only with Developer Mode on.
  networkFolder,

  /// Its shader files were refused. This has its own card, so the page shows nothing more.
  shaderFiles,

  other,
}

/// The author changed what Zenith relies on, so this version isn't supported. Nothing changed.
class AddonUnsupported extends AddonOutcome {
  const AddonUnsupported(this.files, {this.noOutlines = false});

  /// The files of the page when none fits, else what is at the top of the archive, for a report.
  final List<String> files;

  /// Whether the file of the No Outlines setting is the one refused, and not the addon's own.
  final bool noOutlines;
}

/// It didn't work. Everything is as it was, unless [error] is an `UpdateApplyResult` that says the folder is broken.
class AddonFailed extends AddonOutcome {
  const AddonFailed(this.why, [this.error]);

  final AddonFailure why;

  /// What the step said:
  /// - an `UpdateApplyResult` for a write over the installed folder;
  /// - an `ImportResult` for one that puts a new folder in the library;
  /// - an `ArchiveExtractionResult` for an unpack;
  /// - otherwise what was thrown.
  final Object? error;
}

/// The user cancelled the download, or there was nothing to do:
/// another job of this addon was running, it was installed already, or it isn't there.
class AddonCancelled extends AddonOutcome {
  const AddonCancelled();
}

enum AddonFailure {
  /// `addons.json` can't be read or written.
  record,

  /// The mod library or the ZZMI folder isn't set, or the library can't be read.
  library,

  /// The addon's page can't be read.
  page,

  download,

  /// Another download has the file, such as Save to Downloads folder in Browse.
  alreadyDownloading,

  unpack,

  /// The folder or its settings can't be written.
  write,
}

/// Thrown inside a job to end it with [outcome].
class AddonStop implements Exception {
  const AddonStop(this.outcome);

  final AddonOutcome outcome;
}

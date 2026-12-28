import '../../models/addon.dart';
import '../../models/character_info.dart';
import '../mod_manager_service.dart' show DeleteOutcome;

/// How a job on an addon ended, for the page to say. The job asks nothing.
/// Of these it shows only [AddonNotOnReason.shaderFiles] itself.
sealed class AddonOutcome {
  const AddonOutcome();
}

class AddonDone extends AddonOutcome {
  const AddonDone({this.turnedOn, this.notTrashed, this.uiListKept});

  /// What turning it on after an install came to. Null after a job that doesn't switch.
  final AddonTurnedOn? turnedOn;

  /// After a move: the No Outlines mod whose file Censor Remover has now, when it couldn't go to the trash.
  /// It is still in the library as an ordinary mod, and turned off unless even that failed.
  final ({ModInfo mod, DeleteOutcome outcome})? notTrashed;

  /// After a job that put ReShade in place with filters kept off the UI: why it still has its old list of the UI.
  /// Null when it has the newest one, and when filters may cover the UI.
  final AddonOutcome? uiListKept;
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

/// It didn't work. Everything is as it was, except:
/// - with an [error] that is an `UpdateApplyResult` saying that the folder is broken;
/// - after an update of ReShade that ended as [AddonFailure.uiFileGone], or whose [AddonFailure.fileGone] came right after placing:
///   the other files are in place.
class AddonFailed extends AddonOutcome {
  const AddonFailed(this.why, [this.error]);

  final AddonFailure why;

  /// What the step said:
  /// - an `UpdateApplyResult` for a write over the installed folder;
  /// - an `ImportResult` for one that puts a new folder in the library;
  /// - an `ArchiveExtractionResult` for an unpack;
  /// - the line that was found, for [AddonFailure.reShadeListed];
  /// - the path that was found, for [AddonFailure.otherReShade] and [AddonFailure.fileInTheWay];
  /// - the path of what is gone, for [AddonFailure.uiFileGone];
  /// - otherwise what was thrown.
  final Object? error;
}

/// The user cancelled the download, or there was nothing to do:
/// - another job of this addon was running;
/// - it was installed already, or a copy of it is in the library as an ordinary mod;
/// - it isn't there, or the copy to move isn't.
class AddonCancelled extends AddonOutcome {
  const AddonCancelled();
}

enum AddonFailure {
  /// `addons.json` can't be read or written, or for ReShade `reshade.json`.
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

  /// The game runs, and would write its own value over the new one.
  gameRunning,

  /// The XXMI Launcher or the game runs, or nobody can tell whether the launcher does.
  /// The launcher would write its old settings back.
  launcherOpen,

  /// No XXMI Launcher with settings that can be read uses this ZZMI folder.
  noLauncher,

  /// The XXMI Launcher can't load ReShade yet.
  launcherTooOld,

  /// The XXMI Launcher has the line of a ReShade that Zenith didn't install, which it doesn't touch.
  /// The game doesn't start when the file of such a line is moved, so only the line may go.
  reShadeListed,

  /// ZZMI's folder or the game's has a ReShade that Zenith didn't install, which it doesn't touch.
  otherReShade,

  /// A file that Zenith didn't place has the name of one that ReShade needs, and Zenith doesn't touch it.
  fileInTheWay,

  /// A download isn't the file that Zenith expects, so it wasn't used.
  checksum,

  /// ReShade itself is gone from where it was just put, or was before. A virus scanner does that.
  fileGone,

  /// The same for a file that keeps ReShade's filters off the game's UI. The game starts without it.
  uiFileGone,
}

/// Thrown inside a job to end it with [outcome].
class AddonStop implements Exception {
  const AddonStop(this.outcome);

  final AddonOutcome outcome;
}

# Logging

What the app writes in its log, how to write a line, and what the log keeps to itself.

| To read about | Go to |
|---|---|
| What a log line must be good for | [§1](#1-what-it-is-for) |
| Which level, which message, which tag | [§2](#2-levels), [§3](#3-writing-a-line), [§4](#4-tags) |
| How the user's name stays out | [§5](#5-what-is-taken-out) |
| What not to log | [§6](#6-how-much) |
| The files, and how a log starts | [§7](#7-the-file) |
| Lines from an isolate | [§8](#8-isolates) |
| The switch and the buttons in About | [§9](#9-settings) |
| The files of the code | [§10](#10-where-it-lives) |

Not here: what the app tells the user ([`notifications.md`](notifications.md)).

---

## 1. What it is for

**A failure must be clear from the file alone**, since that is what comes with a bug report. For example, GameBanana once answered `200` with an empty body. "Response was not valid JSON" says nothing about that. The url, the status and the length of the body do. `gamebanana_client_test.dart` checks this one ("an empty 200 is diagnosable from the file alone").

## 2. Levels

| Level | Means |
|---|---|
| `debug` | A step of an attempt. Useful to someone who repeats a problem |
| `info` | Something that belongs in the story of the session: a download finished, a snapshot was made, the user confirmed |
| `warning` | A problem that the app **handled**: a retry, a fallback, a file it skipped |
| `error` | Something **didn't happen**. The user was usually told |
| `critical` | The app has no answer: an error nobody caught, a failed start, or a snapshot that failed |

- **Whatever a user would call "it didn't work" is `error` or worse**, since that is what a reader searches for first.
- **A failed snapshot is `critical`** because nothing may be written without one. One refused for lack of space is a `warning`.
- **`error` and `critical` are written to the disk at once.** The rest waits in a buffer, or a scan of the library would be held up by its own log.

## 3. Writing a line

```dart
final _log = Logger('gamebanana.client');   // one per file, at the top

_log.debug('request', fields: {'url': url, 'cache': 'miss'});
_log.warning('retrying', fields: {'reason': 'empty_body', 'attempt': 1});
_log.error('extraction failed', error: e, stack: s, fields: {'archive': name});
```

- **The message says what happened, and the fields say to what.** So `'retrying'` with `attempt=1`, and not `'retrying attempt 1'`. That way a message can be searched for.
- **An exception goes in `error:`**, never in the text. How it looks is decided in one place.
- **Never shorten a path yourself.** The log does that for every line (§5), and needs the real one for it.

**`Logger` is synchronous, and works anywhere**, without a `ref` or a `BuildContext`. The hooks for crashes can't wait for anything.

**Without `Log.install` it writes to the terminal, from `warning` up**, so a test needs no set-up. In the app's own suite, `flutter_test_config.dart` shows a test's lines only when that test fails, since many fail something on purpose.

## 4. Tags

**A tag is the area that owns what is reported**, and not the file that noticed it.

| Tag | What it logs |
|---|---|
| `app` | The start and the header, first run, and closing while something is written |
| `system` | The description of the computer (§7) |
| `gamebanana.client` | Requests, answers, retries, the cache, answers that can't be read |
| `download` | Resuming, names that are taken, and a failed download with its cause (`download failed`). One that stops an update run is `update run halted` under `update` instead. `transfer stalled` and `refused for space` are warnings, since a first stall doesn't end an update |
| `download.pump`, `download.worker` | The isolate that downloads, and lines from inside it (§8) |
| `archive` | Unpacking, 7-Zip, unsafe names |
| `install` | Installing from Browse, with its questions and Turn on. Also `character skins tree not loaded`, whoever needed the tree |
| `update` | The update dialog, and an update run: the press (`update run pressed`), what stopped it (`update run halted`, an error with the cause), how long each stage took (`update stage ended`), and Undo (`update undone`, `update not undone`) |
| `update.apply` | Writing into a mod's folder: an update, with the clearing of the folder before it, a dropped folder, another order of patches |
| `update.check` | The check for mod updates at the start that failed |
| `update.app` | The check for a new version of the app ([`app-updates.md`](app-updates.md)) |
| `update.reinstall` | Reinstalling |
| `snapshot` | Making, restoring and deleting snapshots |
| `metadata` | Sidecars, origins, filling in from GameBanana |
| `origin` | Marking a mod as current, looking up a download's name |
| `sidecar` | An `origin` block whose download has another role than its place says |
| `patch.make`, `patch.store` | Making a patch, and the kept patch files |
| `shaders` | Shader files in ZZMI's folder |
| `storage` | Measuring and cleaning up, for Settings' Storage |
| `mods` | What is done with mods in the library |
| `loadouts` | `loadouts.json`, also when it can't be read or written, every change to a loadout, and what Apply and Add to loadout did |
| `addons` | `addons.json` and `reshade.json`, when they can't be read or written, what went wrong in an install, update, restore, uninstall, move or change of a setting of an addon, and a folder that can't be searched for an addon |
| `ini` | Reading `.ini` files, and one that the key editor refuses |
| `config` | The settings, and an older `config.json` |
| `platform` | Starting the game and the checks before it, opening the browser and folders, the trash, and what is found on the system (Wine, Proton, ZZMI) |
| `fileops` | **Changes to the user's folders, whoever makes them**: links, renames, deletes, mods brought in, shader files, keys written, patch files, addon settings. Also a change in ZZMI's `d3dx_user.ini` or in the XXMI Launcher's list of libraries, and ReShade's files when an update replaces them |
| `ui.notify`, `ui.confirm` | Every notification, and the answers to questions (§6) |
| `flutter`, `isolate`, `zone` | Errors that nobody caught, by where they came out |
| `launch` | The game seen running and closed, and a launch whose game closed at once or never came |
| `log` | The log itself |

**`fileops` cuts across the others on purpose**, to answer "what did it do to my folders". It isn't complete: the clearing of a folder for an update is under `update.apply`, saved versions are under `snapshot`, and what Settings' Storage deletes is under `storage`.

## 5. What is taken out

**The user's account name isn't in the log.** Every folder of the app has it in its path, and Dart puts that path in the text of an exception. So call sites can't be trusted with this. `LogRouter` makes the line, takes the name out, and only then hands it on, so the file, the terminal and the text for the clipboard all get the same.

**In this order** (`LogRedactor`):

1. The home folder becomes `~`.
2. So does any `/home/<name>`, `/Users/<name>` or `<drive>:\Users\<name>`, also of someone else.
3. The account name by itself becomes `<user>`. **Not when it has fewer than three characters**: "pi" is in "copying" and "pipe". The header then says `username_token=skipped`.

A path stays useful that way: `~/.local/share/…/downloads/x.rar`.

**Other names stay in**: a mod's folder, a GameBanana name, a drive's label. Whoever publishes a log should read it first.

**Three things must never be logged:**

- **An archive's password.** The log can't recognise one, so the call has to keep it out. The arguments with it aren't logged. Of a `ProcessException` from that call only the message and the code are, since its text has the whole command. A line says only `password: true` ([`downloads.md`](downloads.md) §12).
- **`PlatformService.osUserName`.**
- **The environment variables as a whole.**

## 6. How much

**A log that nobody can read is a log that nobody reads.**

- **Each change gets a line, and reading gets at most one.** Every link made or removed is a line. A scan of 71 mods is never 71.
- **Questions to the file system aren't logged.** `isModLink` runs for each mod at every scan.
- **Progress isn't logged.** A download reports it twice a second, which can be 3,000 lines.
- **A loop over many items logs its count**, and not a line per item that something else logs already. For eight dropped archives, that is one line beside those that `archive` writes for each.
- **The body of an answer isn't logged**, only its length, and its first 120 characters when it can't be read.

**Every notification is logged, by one hook** (`NotificationCenter.show`), in the language that the user saw. That line is only what the card said. The cause is in a line of the area itself, such as `download failed`.

**Log the answer to a question where it is used** (`logConfirmation`). **And a no as well as a yes**, since something that didn't happen leaves no other trace. "I pressed the button and nothing happened" is often a question that was closed. Not every question does this yet: deleting a mod logs only the yes, and restoring a saved version logs neither.

## 7. The file

**Each start of the app writes its own file, and the newest seven are kept**: `<appData>/logs/zenith_<yyyy-MM-dd_HH-mm-ss>.log`.

- **The name decides which is oldest**, not the file's date, which a sync program may change.
- **Old files go when a new one is opened**, not at the end. An app that crashes never gets there.
- **A file with another name is never deleted or counted.** Users are sent to this folder, and may keep something of their own in it.
- **`game_launch.log` beside them is what the last Launch game printed** on Linux, written by those programs and so not censored ([`launch-game.md`](launch-game.md#the-launch-log)).
- **One run writes at most 16 MB**, and then stops, which it says in the terminal and in the lines that Copy takes. A second file would push out the older runs, and those tell when a problem started.
- **When writing fails, the file is given up, with one warning in the terminal.** The log must never take the app down. A disk that fills up later is noticed too: that error comes through `IOSink.done`, not from the write.

### The header

**The first lines cost nothing**: the app's version, the build (`release`, `profile` or `debug`), the system, Dart, the language, the number of processors, the log's own path, and what is taken out.

**The rest comes a moment later, after the app is on screen**: the distribution, the desktop, and 7-Zip with its version and place. Finding those starts other programs, and on Windows the user would notice the wait.

**A missing 7-Zip is a `warning`**, so a log shows by itself why archives can't be unpacked. Only an installed one is looked for: an app that comes with its own says `missing` too, and can still unpack. **Never look for a program that the app doesn't run**, since a warning about it would look like the cause.

## 8. Isolates

**An isolate can't reach the log, and mustn't open the file**: two writers would mix their lines. It sends its lines as data, and they are logged when they arrive.

- **The one that reads a mod's keys** (`readKeybinds`) returns its lines with its answer, with the time they were made. So they can be out of order in the file.
- **The download worker** sends them as they come (`_kLog`). They get the time at which they arrive, which can be late when the app is busy. The worker's own time is sent along, but isn't used.

## 9. Settings

**In Settings › About, under For bug reports**: the switch for the log file, Open log folder, and Copy for the system info.

- **It is on by default.** A log costs little and goes nowhere, and is no use if it was off when something broke.
- **There is no setting for the level**, on purpose. The one time that details are needed would be the time they were turned off. The file gets everything. The terminal gets less, from `info` up in a release build.
- **Turning it off keeps the file**, since the user may be about to send it. Turning it on starts a new one, with its own header.
- **The switch is read straight from `config.json`** at the start, since the settings load only after the first lines worth keeping. When that can't be read, the log is on: a first run and a broken install are when it is needed.
- **Open log folder opens the folder** and not the newest file. The run that broke may be an older one.
- **Copy takes the version, the system and the last 200 lines, from memory** (`diagnosticsText`). So it works with the file off as well, and the name is out of it already.

## 10. Where it lives

| File in `services/log/` | What it has |
|---|---|
| `logger.dart` | `Logger`, `LogRouter` and `Log` |
| `log_level.dart`, `log_record.dart` | The levels, and one line as data |
| `log_format.dart` | How a line looks in the file and in the terminal |
| `log_redaction.dart` | §5 |
| `log_rotation.dart` | Which files stay |
| `log_sinks.dart` | The terminal, the file and the lines in memory |
| `log_setup.dart` | The app's own router, the hooks for errors, the header |
| `system_probe.dart`, `system_report.dart` | Finding and describing the computer |
| `confirmations.dart` | `logConfirmation` |

`utils/process_probe.dart` runs a program with a time limit that really ends it.

- **`test/no_prints_test.dart` refuses `print` and `debugPrint`.** The lint `avoid_print` misses the second, which is worse: above some 12.8 KB/s it holds lines back, so they come late, in another order or not at all.
- **Nothing that builds the log may log**: `PathHelper`, the redactor, and reading the switch. The log isn't there yet, so it would call itself.

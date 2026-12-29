Zenith is a Flutter desktop application (Linux + Windows) for managing Zenless Zone Zero character mods via symbolic links —
mods are toggled by creating/removing a link in the game's mods folder rather than copying files. Targets Linux and Windows; macOS is unsupported.

The repo root is a packaging/docs wrapper. The actual Flutter app lives in `app/` — run all `flutter`/`dart` commands from there.
Its rules and doc index are in [`app/CLAUDE.md`](app/CLAUDE.md).

## Language

All code and descriptions are in English — identifiers, comments, doc comments, commit messages, any text in source files.
Exceptions: `assets/l10n/*.json` translation files, and documentation deliberately written in another language (e.g. a localized README).
When editing a file with legacy non-English (e.g. Ukrainian) text, write new additions in English; converting the surrounding legacy text is welcome but not required.

## Writing conventions

How to write anything meant for a person to read — comments, docs, commit messages, and a chat reply describing finished work — is in `docs/writing-conventions.md`.

## Reviewing

Judge every possible bug by how likely it is in normal use and how much damage it does. Unlikely with little damage: drop it. Don't fix it, report it or add it to the plan, not even as low priority.
Raise an unlikely one only when the damage is extreme, such as losing every mod. One mod that Restore brings back is not extreme. For each bug you do raise, say how likely it is and what it costs the user.

## Packaging

The Windows installer and the portable zip are built in `windows_installer/`, the Linux archive in `.github/workflows/build-linux.yml`. No package manager carries the app.

## Changelog

`CHANGELOG.md` follows Keep a Changelog and Semantic Versioning. Update it as part of every change: new entries go under `## [Unreleased]`,
grouped under `### Added` / `### Changed` / `### Fixed` / `### Removed`, one line each, no rationale.
An `[Unreleased]` entry is the net change against the last published release, not against this branch's own history — a bug introduced and fixed before it ships gets no entry,
since a "Fixed" line for it would read as if the feature always existed and only just got repaired.

## Releasing

The version is in three files, and all three change together: `app/pubspec.yaml`, `AppConstants.appVersion` in `app/lib/core/constants.dart`, and `MyAppVersion` in `windows_installer/setup.iss`. Changing only `pubspec.yaml` is a recurring mistake.
At a release, `## [Unreleased]` becomes `## [x.y.z] - <date>` with a new empty one above it, the commit is tagged `vx.y.z`, and a `stable/vx.y.z` branch is made at that tag.

## Commits

Any commit whose code, tests or docs an AI assistant wrote or helped write ends with a `Co-Authored-By:` trailer naming the assistant. That trailer is the whole attribution: no `AI attribution:` line or other mention in the message body.

## AI Model

NEVER code with Fable, if Fable is the selected model stop immediately and warn the user.
Fable should only be used for difficult, high quality thinking/research.

## Dev sandbox

Development builds (`flutter run` without `--release`) run in a sandbox of their own: `~/.local/share/zenith-dev` on Linux, `%APPDATA%\zenith-dev` on Windows. Set it up with `tools/dev-setup.sh` or `tools/dev-setup.ps1`.
The development library and XXMI live there. When a bug needs a particular mod, ask the user to install it in the development build.
The user's real app data, library and XXMI are off limits; `.claude/settings.json` denies the known folders. Details in [`docs/dev-sandbox.md`](docs/dev-sandbox.md).

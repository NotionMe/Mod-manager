# Developer documentation

For people working *on* Zenith. How to use the app is in the root [`README.md`](../README.md).

## The app's parts

| Document | About |
|---|---|
| [`app-architecture.md`](app-architecture.md) | The layers of `lib/`: services, platform code, the GameBanana client, text styles and markdown |
| [`configuration.md`](configuration.md) | The app's settings, where they are kept, how to add one, and the Settings page |
| [`logging.md`](logging.md) | What the app writes to its log, and what is hidden in it |
| [`notifications.md`](notifications.md) | When the app tells the user something, and how |
| [`desktop-integration.md`](desktop-integration.md) | The window: its id, its icon, and the title bar that the app draws |
| [`navigation.md`](navigation.md) | Going back and forward through the app, with the keyboard and the mouse |
| [`command-palette.md`](command-palette.md) | The Ctrl K palette and the search field in the title bar |
| [`first-run.md`](first-run.md) | The setup at the first start, and finding ZZMI |
| [`launch-game.md`](launch-game.md) | Launch game, on Windows and through Wine or Proton |
| [`app-updates.md`](app-updates.md) | The check for a new version of the app itself |
| [`building.md`](building.md) | Building the app from source, and how its downloads are made |
| [`dev-sandbox.md`](dev-sandbox.md) | The folder that a development build runs in, and how to set it up |

## The library

| Document | About |
|---|---|
| [`library-screen.md`](library-screen.md) | The character view, All mods, Updates, a mod's page, and the dialogs of a mod |
| [`agent-members.md`](agent-members.md) | Agents made of several characters, such as Sunbringer |
| [`loadouts.md`](loadouts.md) | Saved sets of the mods that are on |
| [`addons.md`](addons.md) | RabbitFX, Censor Remover, HideUID, Agent Viewer and Universal Hide UI, which the app installs, updates and sets up itself |
| [`reshade.md`](reshade.md) | ReShade as an addon: its files, the XXMI Launcher's settings, keeping filters off the UI, and what is known about bans |
| [`key-editing.md`](key-editing.md) | Changing a mod's keys in Edit info |
| [`shader-fixes.md`](shader-fixes.md) | Mods that replace the game's shaders |
| [`deleting-mods.md`](deleting-mods.md) | Deleting a mod to the system's trash |
| [`disk-usage.md`](disk-usage.md) | Settings › Storage: what takes up space, and what may be cleaned up |
| [`mod-reload.md`](mod-reload.md) | Why the app doesn't press F10 for the user |

## Getting mods

| Document | About |
|---|---|
| [`marketplace.md`](marketplace.md) | Browse: the grid, a mod's page, a creator's page, and installing |
| [`gamebanana-api.md`](gamebanana-api.md) | GameBanana's API and how to use it |
| [`downloads.md`](downloads.md) | Downloading archives, the queue, the Downloads panel, and passwords |
| [`importing-mods.md`](importing-mods.md) | Dropping and pasting mods |
| [`metadata-autofill.md`](metadata-autofill.md) | What an install copies from a mod's page |

## Updates and patches

| Document | About |
|---|---|
| [`origin-tracking.md`](origin-tracking.md) | What the app knows about where a mod came from, and how sure it is |
| [`update-checks.md`](update-checks.md) | How the app decides that a mod has a newer version |
| [`applying-updates.md`](applying-updates.md) | How a new version is written over a mod, patches, saved versions and Restore |
| [`update-runs.md`](update-runs.md) | How updates run in the background, and what happens when one fails |
| [`patch-destinations.md`](patch-destinations.md) | Which mod a patch goes into |
| [`cant-save-a-mod.md`](cant-save-a-mod.md) | **For users.** The app's How to fix it opens this, at the release tag of its own version (`AppConstants.cantSaveGuideUrl`) |

## Files that the app writes

| Document | About |
|---|---|
| [`metadata-schema.md`](metadata-schema.md) | The `metadata.json` in each mod: every field, and the rules for saving it |
| [`migrations.md`](migrations.md) | How the app reads what an older version wrote |

`config.json` is in [`configuration.md`](configuration.md), `loadouts.json` in [`loadouts.md`](loadouts.md), `addons.json` in [`addons.md`](addons.md), `reshade.json` in [`reshade.md`](reshade.md), and `shader_fixes.json` in [`shader-fixes.md`](shader-fixes.md).

## Outside this folder

| File | About |
|---|---|
| [`../CLAUDE.md`](../CLAUDE.md) | Rules for the whole repo: language, packaging, the changelog |
| [`../app/CLAUDE.md`](../app/CLAUDE.md) | The app's rules, how to work on it, and an index of these docs |
| [`../CHANGELOG.md`](../CHANGELOG.md) | What changed in each release |

## Rules for these docs

How to write is in [`writing-conventions.md`](writing-conventions.md). On top of that:

- **New docs for developers go in this folder**, and not in the root of the repo.
- **One subject for each doc, as its first line says.** A fact that fits none gets a new doc, not the nearest one.
- **Say what the code does now.** Something planned is named only where it limits what exists, and is marked as planned. What has shipped is for the changelog.
- **A doc stands on its own.** Never point at a planning or scratch file for the reason of something, since those get deleted. Write the reason here. Links to code, `CLAUDE.md` and other docs are fine.
- **The `CLAUDE.md` files have context, rules and links only, in under 200 lines each**, since every session loads them. A rule there takes a line or two. Its explanation, measurement or rejected alternative goes in a doc here.
- **English only**, as `CLAUDE.md` says.

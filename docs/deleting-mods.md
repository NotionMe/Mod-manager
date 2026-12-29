# Deleting mods

**Delete moves the mod's folder to the system trash.** So a mistake is undone in the user's own file manager, where they would look anyway.

| To read about | Go to |
|---|---|
| The steps, and why in that order | [§1](#1-the-steps) |
| How it works on Linux and on Windows | [§2](#2-the-trash-on-each-platform) |
| When the trash can't take it, and Delete for good | [§3](#3-when-the-trash-cant-take-it) |
| The box for the saved versions | [§4](#4-the-saved-versions) |
| What the dialog says | [§5](#5-the-dialog) |
| Deleting several mods | [§6](#6-delete-in-all-mods) |

---

## 1. The steps

**After the confirmation, `ModManagerService.deleteMod` does this, in this order:**

1. **Read the mod's `uid`.** It is in the folder that is about to go, and the saved versions can only be found with it.
2. **Take the link out of ZZMI's mods folder**, if the mod is on. The game may have files open through it, and it would be left as a dead link, which the app never removes by itself.
3. **Take out the mod's shader files** ([`shader-fixes.md`](shader-fixes.md)).
4. **Move the folder to the trash.**
5. **Only then clear the mod's settings**: that it is on, the favourite, the note, the key labels, the character. And its saved versions, when the box was ticked. Loadouts keep it, since it may come back ([`loadouts.md`](loadouts.md) §5.3).

**When the trash refuses, all is as before**: the mod is turned on again if it was on. If that fails it stays off, and the log says so. That is why the settings go last. Cleared first, they would be lost for a mod that is still there.

**Once the folder is gone, the delete has worked**, whatever step 5 does. A part of it that fails is logged and the others go on. What stays is an old setting or some wasted space. Settings go by the folder's name, so a mod that later gets the same name has them.

**A failure is one notification, and a success is silent**, since the user sees the mod go ([`notifications.md`](notifications.md) §1).

**Putting a mod into another as a patch deletes its folder with the same steps**, without a question of its own, and keeps its saved versions. The mod is turned off first and stays off when the trash refuses, since its files are in the other mod by then. One that can't be turned off isn't deleted ([`applying-updates.md`](applying-updates.md#making-an-installed-mod-a-patch)).

**Uninstalling an addon that is a mod uses the same steps too**, without a question, and its saved versions go ([`addons.md`](addons.md#3-the-jobs)). ReShade isn't a mod and only shares step 4: the launcher's settings go back first, and then its folder goes to the trash ([`reshade.md`](reshade.md#uninstall)).

## 2. The trash on each platform

**`PlatformService.moveToTrash` never throws, and gives one of three answers:**

| Answer | Means |
|---|---|
| `trashed` | The folder is in the trash, or on Windows, the user agreed to delete it for good |
| `unavailable` | It is where it was, and there is no trash for it |
| `failed` | It is where it was, for another reason: Windows refused, or the user said no to Windows' own question |

### Linux: `gio trash`

**`gio trash -- <path>`, without a shell.** It knows which trash belongs to which drive. It comes with GLib, which the app needs anyway.

**Everything but exit code 0 is `unavailable`**, also when `gio` is missing. The usual cause is a drive without a trash, such as FAT or NTFS. `gio` says why, but in the user's language, so the text is only logged. A problem with permissions gives `unavailable` too. Delete for good (§3) then works if the user may delete the folder, and otherwise fails and says so.

Rejected:

- **Calling GLib from the runner's own code.** That can't be tested without a window, and `gio` is there anyway.
- **Following the trash specification ourselves**, which GLib does already.
- **`trash-cli`**, one more package for the same.

### Windows: `SHFileOperationW`

**The folder goes to the Recycle Bin** with `FOF_ALLOWUNDO | FOF_WANTNUKEWARNING | FOF_SILENT | FOF_NOERRORUI`. It runs in an isolate, since a large folder takes a while.

- **`FOF_WANTNUKEWARNING` is for a drive without a bin, or a folder too large for it.** Windows would then delete it for good without a word. With the flag it asks first. **A yes deletes the folder for good, and the answer is still `trashed`**: the user chose what Delete for good does. A no is `failed`. So `unavailable` is never needed here.
- **`FOF_NOCONFIRMATION` isn't set**, since it could hide that question. A user who has Explorer ask at every delete is asked twice.
- **Any error, or an answer of no, is `failed`.** So is a file that the game has open, and a path of more than 260 characters, which this call can't do.

Rejected: `IFileOperation`, the newer call. It can do long paths, but takes much more code, and a library rarely has paths that long.

**Not yet run on Windows.** To check there: a mod to the bin and back, a mod on a network drive (Windows should ask), saying no to that question, a file that the game has open, and a path that is too long.

## 3. When the trash can't take it

**The mod stays as it was, and one notification says so**, with the likely reasons and Copy details.

**With `unavailable` it also has Delete for good.** That asks once more, and then does the steps of §1 with the folder deleted from the disk. The app never does this by itself: a delete that turns out to be permanent is worse than one that didn't happen.

**With `failed` it doesn't.** The user just said no, or a file is in use.

Delete for good can be pressed after the user has left the screen, and still cleans up: the selection, an open page of the mod and its tick in All mods go, and the library is read again.

## 4. The saved versions

**One box, ticked by default: delete the saved versions as well.** It is there only when the mod has any.

- **Unticked, they stay**, and Settings' Storage lists them as belonging to a mod that is gone ([`disk-usage.md`](disk-usage.md) §9). The `uid` is in the folder in the trash. So a mod that is put back has its history again, unless its saved versions were cleared in Storage.
- **The number and size come from the manifests** ([`disk-usage.md`](disk-usage.md) §5). A saved version that was left half made isn't counted, but is deleted too.

## 5. The dialog

- **For a mod that is on, it says what changes in the game**: the character goes back to the default look. For an agent with members that is the member the mod changes, or all of them for a mod for the whole agent. For a mod without an agent, the game stops using it.
- **Cancel has the focus**, so Enter on a dialog that just opened never deletes.
- **The size is that of the mod's own files**, and appears when it is measured.

## 6. Delete in All mods

**The ticked mods that the table shows are deleted one by one, with the steps of §1 and one box for all their saved versions.** The confirmation names the first six mods, and gives the total size if all of them were measured before it opened.

- **A mod that can't be deleted stays**, and one notification at the end names them all ([`notifications.md`](notifications.md) §6).
- **A mod that is being written is skipped**, with its own warning ([`library-screen.md`](library-screen.md) §16).
- **Delete for good isn't offered here.** Nobody has looked at each of those mods. It can be done one at a time.

## 7. What is not done

- **The app doesn't empty the trash or put things back from it.** The file manager does.
- **There is no trash of our own as a fallback.** It would keep the files on the disk that the user wanted to clear, and nothing would ever empty it.
- **A mod that comes back under another name keeps that name**, which Windows may do when the old one is taken. The library finds it when the user returns to the window.

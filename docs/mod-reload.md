# Reloading mods in the running game

**The app doesn't do this. The user presses F10 in the game.** A version that did was built, measured and removed. This doc says why, so that nobody builds it again.

Not here: the links that a reload picks up ([`app-architecture.md`](app-architecture.md)).

---

## 1. Only a key press reloads mods

**3DMigoto doesn't watch its mods folder.** No file that is written there makes it read the mods again. Only its hotkey does, which XXMI ships as:

```ini
reload_fixes = no_modifiers VK_F10
```

So reloading for the user means getting an F10 press into the game's window.

## 2. What was measured

**A key press from another program doesn't reach the game reliably.** Measured on KDE Wayland (CachyOS) with the game under Proton. KWin itself was asked which window had the keyboard, with a script over D-Bus, since every answer from the X side was unreliable:

| Step | Result |
|---|---|
| `xdotool` finds the game's window | Works, also on Wayland, since the game runs through XWayland |
| `xdotool windowactivate` gives it the keyboard | Works, KWin confirms it |
| `xdotool key F10` (XTEST), with the keyboard confirmed | Never arrives, 0 of 6 or more presses |
| `xdotool key --window <id> F10` (XSendEvent) | Never arrives |
| `ydotool` (`/dev/uinput`, through `ydotoold`), with the keyboard confirmed | Arrives **sometimes** |
| A real F10 press, in the same state | Works every time |

So the difference is between a sent key and a real one. Which window has the keyboard isn't the problem, since that was confirmed.

**`ydotool` takes event codes and not key names**: `KEY_F10` is 68, and 67 is F9. A wrong code looks just like a key that doesn't arrive. With the right code, and the game's window found and in front, a press still doesn't arrive reliably.

## 3. Why it isn't worth more work

**It would save one key press.** To see whether a mod changed, the user has to look at the game, and then F10 works. The price would be:

- two extra programs (`xdotool`, and `ydotool` on Wayland), a background service (`ydotoold`), and access to `/dev/uinput`;
- the game's window coming to the front at every change of a mod, since a key only reaches the window with the keyboard;
- a message that can't be checked. With the settings that ZZMI ships with (`hunting = 0`, `show_warnings = 0`, `[Logging] calls = 0`), a reload writes and shows nothing. The app could only say that a key was sent, never that the mods were reloaded.

## 4. If it is ever built again

**First check whether a sent key can reach a game under Proton at all** on the desktop it is for. In §2 it can't reliably, and nothing else matters until it does. Then:

- **Never press a key without a window that was found for it.** The window with the keyboard is then the mod manager itself, and such a press can't fail, so it would always be reported as done.
- **Never say that the mods were reloaded.** At most, a key was sent.

# Going back and forward

How the user goes back to where they were, in the whole app. The code is in `screens/shell/back_and_forward.dart` and `utils/place_history.dart`.

## 1. Two ways back

| Press | What it does |
|---|---|
| Alt+Left, the mouse's back button | Goes to where the user was before, also in another part of the app |
| Alt+Right, the mouse's forward button | Undoes going back |
| Escape | Closes the page on top, as the arrow on that page does |

**Back works as in a web browser.** After Find mods it returns from Browse to the character, which the arrow on a page can't do.

**Escape never leaves the part of the app the user is in.** With no page open on top it does nothing.

There are no back and forward buttons in the title bar.

## 2. What counts as a step

- **A step:** another page of the sidebar, a mod's page in the Library, and a mod's or creator's page in Browse.
- **Not a step:** picking a character, selecting a mod, switching tabs, searching and filtering. With those, the user would press back dozens of times to leave a page.
- **The character comes back all the same.** Each place remembers which one was on screen, since a jump to a mod changes it. Browse's search and filters stay as they are now.
- **Several changes in one press are one step.** A jump sets the character, the page and the part of the app one after the other, and only where it ends counts.

**Closing a page is going back to what was under it**, so the next back doesn't open that page again. Forward does.

**A mod that is gone is skipped**, and a renamed one opens under its new name.

The history lasts until the app closes, and holds the last 100 places.

## 3. Who gets the press first

- **Nothing happens while a dialog, a panel or a menu is open.** It handles its own Escape.
- **Whatever has the focus gets a key first** (`addLateKeyEventHandler`): a text field its Escape and Alt+arrows, an open menu its Escape. A `Focus` around the pages wouldn't work, since a click on a card or a link focuses nothing and the key would never arrive.
- **A menu takes the focus when it opens** (`EscapableMenuAnchor`). That is how an open menu is noticed, so a new menu uses it and not a plain `MenuAnchor`. It also makes Arrow Down and Arrow Up go into the menu, and not to the page behind it.
- **A popover that is neither a route nor a menu** is wrapped in `HoldsBackAndForward`, as Browse's character popover is.
- **The mouse's buttons work anywhere under the title bar.** They have been tried only in tests, and not with a real mouse.

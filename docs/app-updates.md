# App updates

How the app finds out that there is a newer release of itself, and what it does with the answer: it shows it.

Not here: newer versions of a mod ([`update-checks.md`](update-checks.md)), which is another question to another site.

---

## 1. Only when the user asks

**The app asks GitHub only when the user presses Check for updates** in Settings › About. It doesn't at the start, when About opens, or on a timer.

The app may check for mod updates at the start, when the user has switched that on ([`update-checks.md`](update-checks.md) §5.1). That switch is about mods and GameBanana, so it doesn't cover this check.

## 2. What it calls

**One request: `GET https://api.github.com/repos/RalkeyOfficial/zenith/releases/latest`** (`AppUpdateService`, with the address made from `AppConstants.repositoryUrl`).

- **It needs no token.** Without one, GitHub allows 60 requests an hour for each IP address, far more than anyone presses.
- **It may take 15 seconds in all.** The answer is a few kilobytes, so it doesn't need the stall timeout that downloads have ([`downloads.md`](downloads.md) §5).
- **GitHub leaves drafts and pre-releases out of `releases/latest`.** The app checks for them again, so it never offers one if that changes.

## 3. What it compares

**The release's tag and the app's own version, as numbers**: `2.10.0` is newer than `2.9.0`. A `v` in front is fine. With the same numbers, a pre-release is older than the release.

| The release | Answer |
|---|---|
| A higher version | Newer |
| The same or a lower version, a draft, or a pre-release such as `3.0.0-beta.1` | Up to date |
| A tag that isn't `major.minor.patch`, such as `v3` or `nightly`, or an answer that isn't a release | Couldn't check. The app doesn't guess |

**Release notes opens the page that the answer names**, and only when that is an `https://github.com/` page. Before the first check, and after one that failed, it opens the list of releases.

## 4. What the user sees

**One line in About, with the time of the check**, or with the reason when it failed: no connection, too many requests (403, 429), no release (404), or an answer that the app can't read, which is any other status too.

- **A build that is itself a pre-release isn't told that it is on the latest version**, since `releases/latest` can't show a newer pre-release. About says that no newer stable release exists, and the small card at the end of Settings says nothing.
- **The text of an error is never shown.** It goes to the log as `update.app` ([`logging.md`](logging.md)), with the url and, when GitHub answered, the status. For an answer that couldn't be read it has the tag, or the first 120 characters of what isn't a release. That is enough to tell a 403, a 429 and a 500 apart.
- **The answer stays until the next check or until the app closes** (`appUpdateResultProvider`), also when the user leaves Settings during the check. A failed check replaces a good answer too. It isn't saved.

## 5. What it doesn't do

**It never downloads or installs anything.** The user gets the new version from the release's page. Replacing a running app has risks of its own, and updating without a press is refused for the app as it is for mods ([`applying-updates.md`](applying-updates.md) §7).

**It doesn't try again by itself.** After a failed check, the next one is the user's.

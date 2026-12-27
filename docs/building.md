# Building Zenith

How to build the app from source and how its downloads are made. Setting up a development build with its own test data is in [`dev-sandbox.md`](dev-sandbox.md).

**Each system builds only its own version.** Flutter can't build the Windows app on Linux, or the other way round. To get a Windows build without a Windows computer, let GitHub make it ([below](#let-github-build-it)).

## What you need

- **Flutter 3.50 or later**, from [flutter.dev](https://docs.flutter.dev/get-started/install).
- **On Linux:** `clang`, `cmake`, `ninja`, `pkg-config`, and the development files of GTK 3, libX11 and libXi. Installing `.rar` and `.7z` mods in your own build also needs `7z` (on Arch the `7zip` package).
- **On Windows:** Visual Studio 2022 with "Desktop development with C++". Installing `.rar` and `.7z` mods in your own build also needs [7-Zip](https://www.7-zip.org/).

## Build it yourself

Run this from the root of the repository:

```bash
cd mod_manager_flutter
flutter pub get
flutter build linux --release      # on Windows: flutter build windows --release
```

| System | The finished app |
|---|---|
| Linux | `mod_manager_flutter/build/linux/x64/release/bundle/` |
| Windows | `mod_manager_flutter\build\windows\x64\runner\Release\` |

The program needs everything in that folder, so move or share the whole folder.

**A release build uses your real library and settings.** Use `flutter run` for development, since it has its own sandbox.

## Let GitHub build it

The workflows in `.github/workflows/` build both versions and add 7-Zip to them, so that `.rar` and `.7z` mods work without installing anything.

- **For a release:** push a tag such as `v3.0.0`. Both downloads are attached to the GitHub release of that tag.
- **For a test:** on GitHub, open Actions, pick a workflow and press Run workflow. The download is under Artifacts when it is done.

| Download | Made by |
|---|---|
| `zenith-<version>-linux-x86_64.tar.gz` | `build-linux.yml` |
| `zenith-<version>-windows-x64.zip` | `build-windows.yml`, with `windows_installer/build_portable.ps1` |

## The Windows installer

**The installer isn't part of a release.** `windows_installer\build_installer.bat` makes one on a Windows computer with [Inno Setup 6](https://jrsoftware.org/isdl.php), as `windows_installer\output\zenith-<version>-windows-x64-setup.exe`. It includes 7-Zip only when `7z.exe`, `7z.dll` and `7-Zip-License.txt` are in `windows_installer\tools\`.

Not yet run since the app is called Zenith.

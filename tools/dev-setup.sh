#!/usr/bin/env bash
# Prepares the sandbox a development build of Zenith runs in: the sandbox folders, a portable XXMI Launcher
# and ZZMI inside it. Run by hand from anywhere; running it again changes nothing that is already there.
# Needs curl, and unzip or bsdtar; Wine to start the launcher.
set -euo pipefail

root="${XDG_DATA_HOME:-$HOME/.local/share}/zenith-dev"
xxmi="$root/XXMI"
launcher="$xxmi/Resources/Bin/XXMI Launcher.exe"

fail() {
  echo "dev-setup: $*" >&2
  exit 1
}

command -v curl >/dev/null || fail "curl is needed"
if command -v unzip >/dev/null; then
  unpack() { unzip -q "$1" -d "$2"; }
elif command -v bsdtar >/dev/null; then
  unpack() { bsdtar -xf "$1" -C "$2"; }
else
  fail "unzip or bsdtar is needed"
fi

# Scratch space sits inside the root so finished folders move into place on the same disk.
tmp=""
cleanup() { if [[ -n "$tmp" ]]; then rm -r -- "$tmp"; fi; }
trap cleanup EXIT

# Downloads the asset of GitHub repo $1's latest release whose name matches the regex $2 and unpacks it into $3.
fetch_latest() {
  local repo="$1" asset="$2" dest="$3" release url
  release=$(curl -fsSL -H "Accept: application/vnd.github+json" "https://api.github.com/repos/$repo/releases/latest") ||
    fail "could not read the latest release of $repo from GitHub"
  url=$(printf '%s\n' "$release" | grep -o "\"browser_download_url\": *\"[^\"]*/$asset\"" | head -n 1 |
    sed 's/.*"\(https:[^"]*\)"$/\1/') || true
  [[ -n "$url" ]] || fail "no asset matching $asset in the latest release of $repo"
  echo "Downloading $url"
  curl -fL --progress-bar -o "$tmp/download.zip" "$url"
  mkdir -p "$dest"
  unpack "$tmp/download.zip" "$dest"
  rm -- "$tmp/download.zip"
}

mkdir -p "$root/app-data" "$root/library" "$xxmi"
echo "Sandbox: $root"

if [[ -f "$launcher" ]]; then
  echo "XXMI Launcher is already there, skipped."
else
  [[ -n "$tmp" ]] || tmp=$(mktemp -d "$root/.dev-setup.XXXXXX")
  fetch_latest SpectrumQT/XXMI-Launcher 'XXMI-Launcher-Portable-v[^"/]*\.zip' "$tmp/xxmi"
  [[ -f "$tmp/xxmi/Resources/Bin/XXMI Launcher.exe" ]] ||
    fail "the XXMI Launcher download has no Resources/Bin/XXMI Launcher.exe at its top"
  # The exe goes in last: it is what marks the launcher as there, so a run stopped partway is redone next time.
  mv -- "$tmp/xxmi/Resources/Bin/XXMI Launcher.exe" "$tmp/launcher.exe"
  shopt -s dotglob
  for entry in "$tmp/xxmi"/*; do
    if [[ -e "$xxmi/${entry##*/}" || -L "$xxmi/${entry##*/}" ]]; then
      cp -a -- "$entry" "$xxmi/"
    else
      mv -- "$entry" "$xxmi/"
    fi
  done
  shopt -u dotglob
  mv -- "$tmp/launcher.exe" "$launcher"
  echo "XXMI Launcher unpacked into $xxmi"
fi

# XXMI reads ZZMI's version from ZZMI/Core/ZZMI/main.ini and keeps no other record of it, so a package placed here
# reads as installed and later updates go through the launcher as usual.
if [[ -e "$xxmi/ZZMI" ]]; then
  echo "ZZMI is already there, skipped."
else
  [[ -n "$tmp" ]] || tmp=$(mktemp -d "$root/.dev-setup.XXXXXX")
  fetch_latest leotorrez/ZZMI-Package 'ZZMI-PACKAGE-v[^"/]*\.zip' "$tmp/zzmi"
  [[ -f "$tmp/zzmi/d3dx.ini" && -f "$tmp/zzmi/Core/ZZMI/main.ini" ]] ||
    fail "the ZZMI download has no d3dx.ini and Core/ZZMI/main.ini at its top"
  mkdir -p "$tmp/zzmi/Mods"
  mv -- "$tmp/zzmi" "$xxmi/ZZMI"
  echo "ZZMI unpacked into $xxmi/ZZMI"
fi

echo
# The launcher has no config until its game folder is set, which is also when it fetches its own libraries into ZZMI.
if [[ ! -f "$xxmi/XXMI Launcher Config.json" ]]; then
  if command -v wine >/dev/null; then
    echo "Starting XXMI Launcher through Wine: set the game folder in it, so it fetches its own libraries into ZZMI."
    (cd "${launcher%/*}" && setsid wine "$launcher" >/dev/null 2>&1 &)
  else
    echo "Wine isn't installed, so XXMI Launcher wasn't started. Install Wine, start \"$launcher\" with it and set the game folder, so it fetches its own libraries into ZZMI."
  fi
fi
echo "From app/, run: flutter run -d linux"

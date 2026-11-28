#!/bin/bash
# Installs (or updates) Doppel.app from the latest GitHub release.
#
#   curl -fsSL https://raw.githubusercontent.com/IyadhKhalfallah/doppel/main/install.sh | bash
#
# Why a script: Doppel isn't notarized by Apple yet, so a DMG downloaded in a
# browser gets macOS's quarantine mark and is blocked on first launch. Files
# downloaded by curl don't get that mark, so Doppel opens normally.
#
# What it does, and nothing else:
#   1. downloads Doppel.dmg from github.com/IyadhKhalfallah/doppel/releases/latest
#   2. checks it's a signed Doppel.app with the expected bundle ID
#   3. copies it to /Applications (or ~/Applications if you can't write there),
#      replacing an older Doppel
#   4. opens it
#
# Options (environment variables):
#   DOPPEL_INSTALL_DIR=/path   install somewhere else
#   DOPPEL_NO_OPEN=1           don't open Doppel afterwards
set -euo pipefail

REPO="IyadhKhalfallah/doppel"
URL="https://github.com/$REPO/releases/latest/download/Doppel.dmg"
BUNDLE_ID="io.github.iyadhkhalfallah.doppel"

say()  { printf '\033[1m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

[[ "$(uname -s)" == "Darwin" ]] || die "Doppel is a Mac app; this installer only runs on macOS."
major="$(sw_vers -productVersion | cut -d. -f1)"
[[ "$major" -ge 13 ]] || die "Doppel needs macOS 13 or later (you have $(sw_vers -productVersion))."

if [[ -n "${DOPPEL_INSTALL_DIR:-}" ]]; then
  dest_dir="$DOPPEL_INSTALL_DIR"
elif [[ -w /Applications ]]; then
  dest_dir="/Applications"
else
  dest_dir="$HOME/Applications"
fi
mkdir -p "$dest_dir"
dest="$dest_dir/Doppel.app"

work="$(mktemp -d "${TMPDIR:-/tmp}/doppel-install.XXXXXX")"
mnt="$work/mnt"
cleanup() {
  hdiutil detach "$mnt" -quiet -force >/dev/null 2>&1 || true
  rm -rf "${work:?}"
}
trap cleanup EXIT

say "Downloading the latest Doppel"
curl -fL --progress-bar -o "$work/Doppel.dmg" "$URL" || die "Download failed. Check your connection, or get it from https://github.com/$REPO/releases/latest"

say "Checking it"
mkdir -p "$mnt"
attached=0
for _ in 1 2 3; do
  if err="$(hdiutil attach "$work/Doppel.dmg" -nobrowse -noautoopen -readonly -quiet -mountpoint "$mnt" 2>&1)"; then
    attached=1; break
  fi
  sleep 1   # a freshly downloaded image can be briefly busy (Spotlight, XProtect)
done
[[ "$attached" == "1" ]] || die "Couldn't open the disk image: $err"
src="$mnt/Doppel.app"
[[ -d "$src" ]] || die "The disk image doesn't contain Doppel.app."
id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$src/Contents/Info.plist" 2>/dev/null || true)"
[[ "$id" == "$BUNDLE_ID" ]] || die "Unexpected app in the download (bundle ID '$id'). Stopping."
codesign --verify --deep --strict "$src" 2>/dev/null || die "The app's signature doesn't verify. Stopping."
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$src/Contents/Info.plist")"

# Quit Doppel only if it's running from the copy we're about to replace.
running_from_dest() { pgrep -f "^$dest/Contents/MacOS/Doppel" >/dev/null 2>&1; }
if running_from_dest; then
  say "Quitting the running Doppel"
  pkill -TERM -f "^$dest/Contents/MacOS/Doppel" >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do running_from_dest || break; sleep 0.5; done
fi

say "Installing Doppel $version to $dest_dir"
if [[ -d "$dest" ]]; then
  old_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$dest/Contents/Info.plist" 2>/dev/null || true)"
  [[ "$old_id" == "$BUNDLE_ID" ]] || die "$dest exists but isn't Doppel. Move it away and run this again."
  rm -rf "${dest:?}"
fi
ditto "$src" "$dest"
# Belt and braces: make sure nothing carried a quarantine mark over.
xattr -dr com.apple.quarantine "$dest" 2>/dev/null || true

say "Done: Doppel $version is in $dest_dir"
if [[ "${DOPPEL_NO_OPEN:-0}" != "1" ]]; then
  open "$dest"
fi
cat <<EOF

  Doppel updates itself from now on (Doppel › Check for Updates…).
  Unofficial; not affiliated with Anthropic. Source: https://github.com/$REPO
EOF

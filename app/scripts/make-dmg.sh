#!/bin/bash
# Packages Doppel.app into a drag-to-install DMG.
# Usage: make-dmg.sh <path/to/Doppel.app> <out.dmg>
# The window layout needs Finder scripting; without it you still get a
# working (plain) DMG.
set -euo pipefail

APP="$1"; OUT="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"
VOL="Doppel"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/doppel-dmg.XXXXXX")"
trap 'hdiutil detach "/Volumes/$VOL" -quiet -force 2>/dev/null || true; rm -rf "$WORK"' EXIT

echo "==> Drawing the DMG background"
swift "$HERE/make-dmg-background.swift" "$WORK/bg@2x.png"
sips -z 800 1320 "$WORK/bg@2x.png" >/dev/null   # the drawing scale depends on the screen; pin it
sips -z 400 660 "$WORK/bg@2x.png" --out "$WORK/bg.png" >/dev/null
mkdir -p "$WORK/stage/.background"
tiffutil -cathidpicheck "$WORK/bg.png" "$WORK/bg@2x.png" -out "$WORK/stage/.background/background.tiff"

cp -R "$APP" "$WORK/stage/Doppel.app"
ln -s /Applications "$WORK/stage/Applications"

echo "==> Creating the disk image"
# Make sure no older "Doppel" volume is in the way.
hdiutil detach "/Volumes/$VOL" -quiet -force 2>/dev/null || true
hdiutil create -quiet -srcfolder "$WORK/stage" -volname "$VOL" -fs HFS+ \
  -format UDRW -size 400m "$WORK/rw.dmg"
hdiutil attach -quiet -readwrite -noverify -noautoopen "$WORK/rw.dmg"

echo "==> Laying out the window"
if osascript <<OSA >/dev/null 2>&1
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 520}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 128
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "Doppel.app" of container window to {165, 200}
    set position of item "Applications" of container window to {495, 200}
    update without registering applications
    delay 1
    close
  end tell
end tell
OSA
then
  echo "    styled window applied"
else
  echo "    Finder scripting unavailable: making a plain DMG"
fi
# Custom volume icon
if [[ -f "$APP/Contents/Resources/AppIcon.icns" ]]; then
  cp "$APP/Contents/Resources/AppIcon.icns" "/Volumes/$VOL/.VolumeIcon.icns"
  if command -v SetFile >/dev/null 2>&1; then
    SetFile -c icnC "/Volumes/$VOL/.VolumeIcon.icns" || true
    SetFile -a C "/Volumes/$VOL" || true
  fi
fi
rm -rf "/Volumes/$VOL/.fseventsd"
chmod -Rf go-w "/Volumes/$VOL" 2>/dev/null || true
sync
hdiutil detach "/Volumes/$VOL" -quiet

echo "==> Compressing"
rm -f "$OUT"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$OUT"
echo "==> Built $OUT ($(du -h "$OUT" | cut -f1))"

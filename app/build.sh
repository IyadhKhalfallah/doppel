#!/bin/bash
# Builds a universal Doppel.app (Apple silicon + Intel) into app/build/.
# Needs Xcode (or the Command Line Tools with a full Swift toolchain).
set -euo pipefail
cd "$(dirname "$0")"

VERSION="$(sed -n 's/^DOPPEL_VERSION="\(.*\)"$/\1/p' ../doppel)"
[[ -n "$VERSION" ]] || { echo "Couldn't read the version from ../doppel" >&2; exit 1; }
ARCHS=(--arch arm64 --arch x86_64)
[[ "${DOPPEL_NATIVE_ONLY:-0}" == "1" ]] && ARCHS=()

echo "==> Building Doppel $VERSION"
swift build -c release ${ARCHS[@]+"${ARCHS[@]}"}
BIN_DIR="$(swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)"

OUT="build/Doppel.app"
rm -rf build
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BIN_DIR/Doppel" "$OUT/Contents/MacOS/Doppel"
install -m 0755 ../doppel "$OUT/Contents/Resources/doppel"
sed "s/__VERSION__/$VERSION/g" Info.plist > "$OUT/Contents/Info.plist"

echo "==> Drawing the icon"
ICONSET="build/AppIcon.iconset"
mkdir -p "$ICONSET"
swift scripts/make-icon.swift build/icon.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$OUT/Contents/Resources/AppIcon.icns"

echo "==> Signing (ad hoc)"
codesign --force --deep --sign - "$OUT"
codesign --verify "$OUT"

ditto -c -k --keepParent "$OUT" "build/Doppel-$VERSION.zip"
if [[ "${DOPPEL_NO_DMG:-0}" != "1" ]]; then
  bash scripts/make-dmg.sh "$OUT" "build/Doppel-$VERSION.dmg"
fi
echo "==> Built $OUT, build/Doppel-$VERSION.zip$([[ "${DOPPEL_NO_DMG:-0}" == "1" ]] || printf ' and build/Doppel-%s.dmg' "$VERSION")"

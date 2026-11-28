#!/bin/bash
# Writes the Sparkle appcast for one release.
# Usage: make-appcast.sh <Doppel-x.y.z.zip> <version> <out.xml>
# Signs with SPARKLE_PRIVATE_KEY (CI secret) if set, otherwise with the key in
# the login Keychain (account "doppel", made by Sparkle's generate_keys).
set -euo pipefail
ZIP="$1"; VERSION="$2"; OUT="$3"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
SIGN="$HERE/.build/artifacts/sparkle/Sparkle/bin/sign_update"
[[ -x "$SIGN" ]] || { echo "sign_update not found; run swift package resolve in app/" >&2; exit 1; }

if [[ -n "${SPARKLE_PRIVATE_KEY:-}" ]]; then
  ATTRS="$(printf '%s' "$SPARKLE_PRIVATE_KEY" | "$SIGN" --ed-key-file - "$ZIP")"
else
  ATTRS="$("$SIGN" --account doppel "$ZIP")"
fi
[[ "$ATTRS" == *edSignature* ]] || { echo "Signing failed" >&2; exit 1; }

REPO="https://github.com/IyadhKhalfallah/doppel"
URL="${DOPPEL_DOWNLOAD_BASE:-$REPO/releases/download/v$VERSION}/$(basename "$ZIP")"
cat > "$OUT" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Doppel</title>
    <link>$REPO</link>
    <item>
      <title>Doppel $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$VERSION</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>$REPO/releases/tag/v$VERSION</sparkle:fullReleaseNotesLink>
      <description><![CDATA[<p>See what's new in <a href="$REPO/releases/tag/v$VERSION">the release notes</a>.</p>]]></description>
      <enclosure url="$URL" type="application/octet-stream" $ATTRS />
    </item>
  </channel>
</rss>
XML
echo "==> Wrote $OUT"

#!/bin/bash
# Integration tests for doppel. macOS only (needs codesign, plutil, PlistBuddy).
#
# Everything happens inside a throwaway HOME with a fake Claude.app, so the
# tests never touch your real Claude, its data, or LaunchServices.

set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DOPPEL="$ROOT/doppel"
PB=/usr/libexec/PlistBuddy

[[ "$(uname -s)" == "Darwin" ]] || { echo "tests need macOS"; exit 1; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/doppel-test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home"
export DOPPEL_SOURCE_APP="$TMP/src/Claude.app"
export DOPPEL_NO_LSREGISTER=1
export NO_COLOR=1
unset CLAUDE_CONFIG_DIR
mkdir -p "$HOME"

PASS=0 FAIL=0 CURRENT=""
t()    { CURRENT="$1"; printf '\n# %s\n' "$1"; }
pass() { PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); printf '  FAIL %s  (in: %s)\n' "$1" "$CURRENT"; }
check() { local desc="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$desc"; else fail "$desc"; fi; }
refute() { local desc="$1"; shift; if "$@" >/dev/null 2>&1; then fail "$desc"; else pass "$desc"; fi; }
plist() { "$PB" -c "Print :$2" "$1" 2>/dev/null; }

make_fake_claude() {
  local app="$DOPPEL_SOURCE_APP" version="$1"
  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks/Claude Helper.app/Contents/MacOS"
  cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Claude</string>
  <key>CFBundleIdentifier</key><string>com.anthropic.claudefordesktop</string>
  <key>CFBundleName</key><string>Claude</string>
  <key>CFBundleDisplayName</key><string>Claude</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLSchemes</key><array><string>claude</string></array>
  </dict></array>
</dict></plist>
EOF
  # The fake binary records how it was launched.
  cat > "$app/Contents/MacOS/Claude" <<'EOF'
#!/bin/bash
{ echo "ARGS=$*"; echo "CLAUDE_CONFIG_DIR=${CLAUDE_CONFIG_DIR-<unset>}"; } > "$HOME/launch.log"
EOF
  chmod +x "$app/Contents/MacOS/Claude"
  printf '#!/bin/sh\n' > "$app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper"
  chmod +x "$app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper"
  codesign --force --deep --sign - "$app" >/dev/null 2>&1
}

make_fake_claude "1.0.0"
SRC_SUM="$(find "$DOPPEL_SOURCE_APP" -type f -exec md5 -q {} + | md5 -q)"

# Fake data for the user's normal Claude, which doppel must never modify.
DEFAULT_DATA="$HOME/Library/Application Support/Claude"
mkdir -p "$DEFAULT_DATA/claude-code-sessions/org1/acct1" "$HOME/.claude"
echo '{"id":"s1"}' > "$DEFAULT_DATA/claude-code-sessions/org1/acct1/local_s1.json"
echo "personal" > "$HOME/.claude/CLAUDE.md"
default_sum() { find "$DEFAULT_DATA" "$HOME/.claude" -type f -exec md5 -q {} + | md5 -q; }
DEFAULT_SUM="$(default_sum)"

APP="$HOME/Applications/Claude Work.app"
DATA="$HOME/Library/Application Support/Claude-Work"

# ---------------------------------------------------------------------------
t "help and version"
check "help exits 0" "$DOPPEL" help
check "version prints" bash -c "'$DOPPEL' version | grep -q '^doppel '"
refute "unknown command fails" "$DOPPEL" frobnicate

t "create validates input"
refute "rejects 'default'" "$DOPPEL" create default --yes
refute "rejects uppercase" "$DOPPEL" create Work --yes
refute "rejects default data dir" "$DOPPEL" create work --data-dir "$DEFAULT_DATA" --yes
refute "rejects path inside default data dir" "$DOPPEL" create work --data-dir "$DEFAULT_DATA/sub" --yes
refute "rejects ~/.claude as code dir" "$DOPPEL" create work --code-dir "$HOME/.claude" --yes
refute "rejects HOME as data dir" "$DOPPEL" create work --data-dir "$HOME" --yes
refute "rejects the base bundle id" "$DOPPEL" create work --bundle-id com.anthropic.claudefordesktop --yes
check "nothing was created" test ! -e "$APP"

t "create work"
check "create succeeds" "$DOPPEL" create work --yes
check "app exists" test -d "$APP"
check "profile saved" test -f "$HOME/.config/doppel/profiles/work.conf"
check "own bundle id" test "$(plist "$APP/Contents/Info.plist" CFBundleIdentifier)" = "com.anthropic.claudefordesktop.work"
check "display name set" test "$(plist "$APP/Contents/Info.plist" CFBundleDisplayName)" = "Claude Work"
check "CFBundleName unchanged (helper crash guard)" test "$(plist "$APP/Contents/Info.plist" CFBundleName)" = "Claude"
refute "claude:// removed" "$PB" -c "Print :CFBundleURLTypes" "$APP/Contents/Info.plist"
check "executable is launcher" test "$(plist "$APP/Contents/Info.plist" CFBundleExecutable)" = "doppel-launch"
check "signature verifies" codesign --verify "$APP"
check "data dir created" test -d "$DATA"
check "code dir created" test -d "$HOME/.claude-work"
check "code dir is private" test "$(stat -f %Lp "$HOME/.claude-work")" = "700"
refute "duplicate create fails" "$DOPPEL" create work --yes

t "launcher isolates folders"
rm -f "$HOME/launch.log"
CLAUDE_CONFIG_DIR=/should/be/overridden "$APP/Contents/MacOS/doppel-launch" --extra
check "uses own data dir" grep -qF -- "--user-data-dir=$DATA" "$HOME/launch.log"
check "passes extra args" grep -qF -- "--extra" "$HOME/launch.log"
check "uses own code dir" grep -qF "CLAUDE_CONFIG_DIR=$HOME/.claude-work" "$HOME/launch.log"

t "share on/off"
check "share on" "$DOPPEL" share work on
rm -f "$HOME/launch.log"; CLAUDE_CONFIG_DIR=/x "$APP/Contents/MacOS/doppel-launch"
check "config dir unset when shared" grep -qF "CLAUDE_CONFIG_DIR=<unset>" "$HOME/launch.log"
check "share off" "$DOPPEL" share work off
rm -f "$HOME/launch.log"; "$APP/Contents/MacOS/doppel-launch"
check "own code dir again" grep -qF "CLAUDE_CONFIG_DIR=$HOME/.claude-work" "$HOME/launch.log"
refute "bad share arg fails" "$DOPPEL" share work maybe

t "create with spaces and shared code dir"
check "create personal" "$DOPPEL" create side --name "Claude Side Projects" --share-code-dir --yes
check "app with spaces exists" test -d "$HOME/Applications/Claude Side Projects.app"
rm -f "$HOME/launch.log"; "$HOME/Applications/Claude Side Projects.app/Contents/MacOS/doppel-launch"
check "data dir with spaces passed intact" grep -qF -- "--user-data-dir=$HOME/Library/Application Support/Claude-Side" "$HOME/launch.log"
refute "second profile can't reuse a data dir" "$DOPPEL" create other --data-dir "$DATA" --yes

t "list"
check "list shows profiles" bash -c "'$DOPPEL' list | grep -q '^work'"

t "doctor"
check "doctor clean" "$DOPPEL" doctor
make_fake_claude "1.1.0"
refute "doctor flags outdated copy" "$DOPPEL" doctor
check "doctor --fix rebuilds" "$DOPPEL" doctor --fix --yes
check "version updated" test "$(plist "$APP/Contents/Info.plist" CFBundleShortVersionString)" = "1.1.0"
check "doctor clean after fix" "$DOPPEL" doctor
plutil -replace CFBundleName -string "Claude Work" "$APP/Contents/Info.plist"
refute "doctor flags renamed bundle" "$DOPPEL" doctor
check "rebuild repairs it" "$DOPPEL" rebuild work --yes
check "doctor clean again" "$DOPPEL" doctor
SRC_SUM="$(find "$DOPPEL_SOURCE_APP" -type f -exec md5 -q {} + | md5 -q)"

t "doctor sees unmanaged copies"
cp -R "$APP" "$HOME/Applications/Claude Old.app"
plutil -replace CFBundleIdentifier -string "com.anthropic.claudefordesktop.old" "$HOME/Applications/Claude Old.app/Contents/Info.plist"
check "reports unmanaged copy" bash -c "'$DOPPEL' doctor | grep -q \"doesn't manage\""
rm -rf "$HOME/Applications/Claude Old.app"

t "rebuild keeps data"
echo "login" > "$DATA/Cookies"
check "rebuild --all" "$DOPPEL" rebuild --all --yes
check "data kept" grep -q login "$DATA/Cookies"
check "no leftover build folders" bash -c "! ls -a '$HOME/Applications' | grep -q '^\.doppel-'"

t "copy-sessions"
refute "never writes to default" "$DOPPEL" copy-sessions work default
check "copy default -> work" "$DOPPEL" copy-sessions default work
check "session copied" test -f "$DATA/claude-code-sessions/org1/acct1/local_s1.json"
echo '{"id":"s1","mine":true}' > "$DATA/claude-code-sessions/org1/acct1/local_s1.json"
check "copy again" "$DOPPEL" copy-sessions default work
check "existing session not overwritten" grep -q mine "$DATA/claude-code-sessions/org1/acct1/local_s1.json"
check "target backed up first" bash -c "ls -d '$DATA'/claude-code-sessions.bak-* >/dev/null"

t "backup"
check "backup default" "$DOPPEL" backup default
check "backup folder exists" bash -c "ls -d '$HOME'/doppel-backups/default-* >/dev/null"

t "remove"
check "remove side (keep data)" "$DOPPEL" remove side --yes
check "app gone" test ! -e "$HOME/Applications/Claude Side Projects.app"
check "data kept without --purge" test -d "$HOME/Library/Application Support/Claude-Side"
check "remove work --purge" "$DOPPEL" remove work --purge --yes
check "work app gone" test ! -e "$APP"
check "work data gone" test ! -e "$DATA"
check "work code dir gone" test ! -e "$HOME/.claude-work"
refute "profile gone" "$DOPPEL" open work

t "normal Claude untouched"
check "source app unchanged" test "$(find "$DOPPEL_SOURCE_APP" -type f -exec md5 -q {} + | md5 -q)" = "$SRC_SUM"
check "default data + ~/.claude unchanged" test "$(default_sum)" = "$DEFAULT_SUM"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[[ "$FAIL" == "0" ]]

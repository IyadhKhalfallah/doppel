# Contributing to doppel

Thanks for helping! doppel is small on purpose: one bash script, no dependencies.

## Ground rules

- **Never write to the user's normal Claude.** Any new path doppel writes to or deletes must go through `assert_safe_target` / `safe_rm_rf`. The test suite checks that `/Applications/Claude.app`, `~/Library/Application Support/Claude` and `~/.claude` stay byte-for-byte unchanged. Keep it that way.
- **bash 3.2.** macOS ships bash 3.2, so no associative arrays, `mapfile`, `${var,,}` or `declare -n`.
- **No new dependencies.** Only tools that ship with macOS (`plutil`, `PlistBuddy`, `codesign`, `rsync`…).
- **Explain what you'll touch.** Anything destructive asks first (or honors `--yes`) and says exactly which path it affects.

## Running the checks

```bash
brew install shellcheck
make lint
make test
```

The tests build a fake `Claude.app` inside a throwaway `HOME` and set `DOPPEL_NO_LSREGISTER=1`, so they never touch your real setup.

To try a change against your real Claude without touching your real profiles, use a scratch HOME:

```bash
HOME=$(mktemp -d) DOPPEL_NO_LSREGISTER=1 ./doppel create test --yes
```

## The desktop app

`app/` is a SwiftUI app (macOS 13+) built with Swift Package Manager. It never changes files itself: every action runs the bundled `doppel` script, and it reads `doppel list --json` and `doppel doctor --json`. New features therefore go into the script first, with tests, and the app calls them.

```bash
make app                                   # universal build, .zip and .dmg into app/build/
DOPPEL_NATIVE_ONLY=1 DOPPEL_NO_DMG=1 bash app/build.sh   # faster: this Mac's architecture, no DMG
```

To try the app without touching your real profiles, give it a scratch HOME:

```bash
open -n --env HOME="$(mktemp -d)" --env DOPPEL_NO_LSREGISTER=1 app/build/Doppel.app
```

`app/Sources/Doppel/DebugSnapshot.swift` can render the app's windows to PNG (for screenshots and visual checks) when `DOPPEL_SNAPSHOT_DIR` is set.

Development switches (environment variables, never set in normal use):

| Variable | Effect |
|---|---|
| `DOPPEL_FEED_URL` | Use another appcast, e.g. a local one, to test self-updates |
| `DOPPEL_UPDATE_TEST=1` | Check for updates at launch and download silently (installs on quit) |
| `DOPPEL_SELF_MOVE_TEST_DEST=<dir>` | Accept the move-to-Applications prompt and move into `<dir>` |
| `DOPPEL_NO_SELF_MOVE=1`, `DOPPEL_NO_NOTIFY=1` | Skip the move prompt / notifications |

### Releasing

1. Bump `DOPPEL_VERSION` in `doppel` and add the changes to `CHANGELOG.md`.
2. Tag and push: `git tag vX.Y.Z && git push origin vX.Y.Z`.
3. CI builds the app, signs the update with the `SPARKLE_PRIVATE_KEY` secret, and attaches `Doppel.dmg`, `Doppel-X.Y.Z.dmg`, `Doppel-X.Y.Z.zip` and `appcast.xml` to the release. Without that secret it attaches nothing, because a release without a matching signed appcast would break self-updates.

## Reporting bugs

Please include:

- the output of `doppel doctor`
- your macOS version and chip (Apple silicon or Intel)
- your Claude Desktop version
- what you ran and what happened

Claude updates often change things. If a new Claude version broke doppel, say which version.

## Pull requests

- Keep them focused, one change per PR.
- Add or update a test in `tests/run.sh` for any behavior change.
- Add a line under **Unreleased** in `CHANGELOG.md`.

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

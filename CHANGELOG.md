# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- A drag-to-install **DMG** for Doppel.app, with a styled window and volume icon. Releases now get the DMG and the zip attached automatically by CI.

## [0.2.0] - 2026-11-28

### Added
- **Doppel.app**, a native macOS app for everything the CLI does: create, update, share, copy sessions, back up, remove, health checks, an update banner when Claude updates, a menu bar menu, and one-click adoption of copies made by hand. It runs the bundled `doppel` script for every change.
- `list --json` and `doctor --json` for the app and for scripts.
- `doctor` finds copies doppel doesn't manage and prints the exact command to adopt them, including their data folder and sharing setting.
- `create --copy-sessions-from <default|profile>`.
- `copy-sessions --with-worktrees` also copies `git-worktrees.json` when the target has none.
- `-y` / `--yes` works before the command.

### Changed
- Profile files are parsed line by line instead of being sourced, so a damaged or edited file can't run code. (Profiles made by 0.1.0 need to be created again.)
- Default app names title-case hyphenated profile names (`client-a` → "Claude Client A"), and "Claude" itself is refused as a name.
- `share on|off` only rewrites the launcher and re-signs, instead of rebuilding the whole copy.
- One more Anthropic-only entitlement (`com.apple.developer.icloud-services`) is dropped when re-signing.

## [0.1.0] - 2026-11-27

### Added
- `create`, `list`, `open`, `remove`: manage side-by-side copies of Claude Desktop, each with its own bundle ID, data folder and Claude Code folder.
- `share on|off` and `--share-code-dir` to share `~/.claude` with your normal Claude.
- `rebuild` (and `--all`) to refresh copies after Claude updates, built in a temporary folder and swapped in only on success.
- `copy-sessions` to copy the Code tab's session list between profiles, with an automatic backup.
- `backup` for a profile's or your normal Claude's data folder.
- `doctor [--fix]` to detect the helper-name crash, missing launchers, `claude://` conflicts, outdated copies, bad signatures and unmanaged copies.
- `code <name>` to run the Claude Code CLI with a profile's config folder.
- Guards that refuse to write to `/Applications/Claude.app`, `~/Library/Application Support/Claude` or `~/.claude`.
- Integration test suite using a fake Claude.app in a throwaway HOME, and CI on macOS.

[Unreleased]: https://github.com/IyadhKhalfallah/doppel/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/IyadhKhalfallah/doppel/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/IyadhKhalfallah/doppel/releases/tag/v0.1.0

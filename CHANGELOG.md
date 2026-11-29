# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- **doppel for Windows (preview)** in `windows/`: the same commands as on macOS (`create`, `list`, `open`, `code`, `share`, `style`, `copy-sessions`, `backup`, `rebuild`, `doctor`, `remove`) in Windows PowerShell 5.1. Each profile is a Start menu shortcut to a small launcher that starts the installed Claude package with its own `--user-data-dir` and `CLAUDE_CONFIG_DIR`, so there's no copy of the app and nothing to rebuild when Claude updates. Badged `.ico` icons, a one-line installer (`irm … | iex`), integration tests against a stand-in Claude, and a `windows-latest` CI job.
- `windows/check-windows.ps1`: the feasibility check behind it, with results on Windows 11 in `windows/RESULTS.md`.
- `install.sh`: one-command install and update (`curl … | bash`) that avoids macOS's Gatekeeper prompt for the not-yet-notarized app. It checks the bundle ID and signature before installing.
- The DMG window and README explain the "Doppel Not Opened" message and the Open Anyway steps.

## [0.3.0] - 2026-11-28

### Added
- **Profile icons.** Each copy gets a coloured badge with its initials on its Dock, ⌘Tab and Spotlight icon. `create --color/--label`, `doppel style`, and controls in the app. Drawn with built-in macOS tools only.
- **Automatic profile updates.** When Claude updates, Doppel.app rebuilds copies that aren't running in the background and running ones once they quit, with notifications. Optional launch at login, starting in the menu bar.
- **Self-updating app** through Sparkle: Doppel checks a signed appcast attached to each release and installs new versions in one click (or automatically).
- **Self-move:** opening Doppel from the DMG offers to move it to Applications, relaunch and eject the disk.
- A drag-to-install **DMG** with a styled window and volume icon. CI attaches `Doppel.dmg` (always the latest), the versioned DMG and zip, and `appcast.xml` to releases.
- `doctor` flags copies missing their profile icon; `list --json` includes colour, label, icon and the palette.

### Changed
- New profiles take a colour that no other profile uses. Red and orange are never picked automatically.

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

[Unreleased]: https://github.com/IyadhKhalfallah/doppel/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/IyadhKhalfallah/doppel/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/IyadhKhalfallah/doppel/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/IyadhKhalfallah/doppel/releases/tag/v0.1.0

# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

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

[Unreleased]: https://github.com/IyadhKhalfallah/doppel/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/IyadhKhalfallah/doppel/releases/tag/v0.1.0

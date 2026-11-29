# doppel for Windows (preview)

**Run several Claude Desktop accounts side by side on Windows.** Work and personal, or one per client: each opens from its own Start menu entry, and all can be open at the same time.

> [!IMPORTANT]
> doppel is an **unofficial** community tool. Anthropic doesn't make, endorse or support it. Starting Claude with its own data folder isn't something Anthropic supports, so a Claude update can break it at any time.

## How it works

Claude Desktop for Windows is an MSIX package. If you start it with its own data folder (`--user-data-dir`), a second Claude runs next to your normal one, with its own login, and keeps its package identity, so updates and Cowork still work. We [checked this on Windows 11](RESULTS.md).

So on Windows, a doppel profile is **not a copy of the app**:

| | Your normal Claude | A doppel profile |
|---|---|---|
| App | the installed Claude package (only read, never changed) | the **same** installed Claude |
| Opened from | Start menu › Claude | Start menu › **Claude Work** (a shortcut to doppel's small launcher) |
| Data (login, settings, connectors) | `%LOCALAPPDATA%\Claude-Data\claude_…` | `%LOCALAPPDATA%\Claude-Work` |
| Claude Code config | `%USERPROFILE%\.claude` | `%USERPROFILE%\.claude-work`, or shared with `.claude` if you choose |
| Updates | Claude updates itself | follows automatically: there's nothing to rebuild |

The launcher (`doppel-launch.exe`) is compiled on your PC from source inside [`doppel.ps1`](doppel.ps1). Each time it runs, it reads the profile file and starts Claude with that profile's folders.

## Install

Open **PowerShell** (no admin needed) and run:

```powershell
irm https://raw.githubusercontent.com/IyadhKhalfallah/doppel/main/windows/install.ps1 | iex
```

This puts `doppel.ps1` and `doppel.cmd` in `%LOCALAPPDATA%\Programs\doppel` and adds that folder to your PATH. [Read the script](install.ps1) first if you like; it's short. Run it again to update.

Or from a clone: `windows\doppel.cmd <command>`.

Requirements: Windows 10 or 11 with Claude Desktop installed from [claude.ai/download](https://claude.ai/download). Windows PowerShell 5.1, which every Windows has, does the work; from PowerShell 7, doppel hands over to it.

## Use

```powershell
doppel create work
doppel open work         # or Start menu › Claude Work
```

### First sign-in

In the new window:

1. Choose **Continue with email** and **type the code** from the email. Don't click the link in the email, and don't use "Continue with Google": both finish through a `claude://` link, and Windows sends those to your normal Claude.
2. If Claude asks you to **sign in again to verify your device**, use the email code again. The profile counts as a new device.

Your normal Claude keeps running the whole time.

## Commands

| Command | What it does |
|---|---|
| `doppel create <name> [options]` | Make a profile. Options: `--name "Claude Work"`, `--share-code-dir`, `--copy-sessions-from default\|<profile>`, `--color <colour>`, `--label XY`, `--data-dir <path>`, `--code-dir <path>`, `--desktop` (also a desktop shortcut) |
| `doppel list [--json]` | Show profiles, their folders and whether they're running |
| `doppel open <name>` | Open a profile (`default` opens your normal Claude) |
| `doppel code <name> [args]` | Run the Claude Code CLI with that profile's config folder |
| `doppel share <name> on\|off` | Share `%USERPROFILE%\.claude` with your normal Claude, or go back to the profile's own Code folder (applies the next time the profile opens) |
| `doppel style <name> [--color c] [--label XY]` | Change the Start menu icon's badge. Colours: indigo, blue, teal, green, orange, pink, purple, red, gray, or `none` |
| `doppel copy-sessions <from> <to> [--with-worktrees]` | Copy the Code tab's session list, e.g. `default work`. Backs up the target first and never overwrites |
| `doppel backup [<name>\|default]` | Back up a data folder to `%USERPROFILE%\doppel-backups` (skips the large Cowork VM image) |
| `doppel rebuild <name>… \| --all` | Recreate shortcuts, icons and the launcher. Logins and data are kept |
| `doppel doctor [--fix] [--json]` | Check everything. `--fix` repairs missing or wrong shortcuts, icons and the launcher |
| `doppel remove <name> [--purge]` | Remove a profile. `--purge` also deletes its folders, but only folders doppel created (each holds a `.doppel-profile` marker). Links and junctions inside them are removed as links, never followed |

Add `-y` / `--yes` to skip confirmations.

To quit a profile completely (for `copy-sessions`, `backup` or `remove`), use **Quit** from its tray icon. Closing the window only hides it.

## Good to know

- **Taskbar:** all Claude windows share one taskbar icon, because Windows groups them by the Claude package. The coloured badge shows on the profile's Start menu and desktop shortcuts.
- **Shared Code folder:** don't continue the *same* Code session in two apps at once: both would write to one history file. Different sessions at the same time are fine.
- **Chats, Projects and cloud sessions** live on your account, so they appear as soon as you sign in. Code sessions started from the desktop app can be copied with `copy-sessions`.

## What doppel touches

**It never writes to:**

- the Claude package (`C:\Program Files\WindowsApps\Claude_…`)
- your normal Claude's data folder (`%LOCALAPPDATA%\Claude-Data\…`, and the older `%APPDATA%\Claude`)
- `%USERPROFILE%\.claude`. It's only used when you turn sharing on, and then *Claude* reads and writes it, as your normal Claude does.

doppel refuses profile folders that are inside those folders or contain them. It also refuses whole drives, network folders, and folders that contain your user folder, AppData, Documents, Downloads or OneDrive. Profiles can't share or nest folders. Real paths are compared, so junctions and short names don't get around the checks. The launcher checks again every time it opens a profile, so a hand-edited profile file can't point Claude at your normal folders.

It writes only:

- its own files in `%APPDATA%\doppel` (profiles, icons, launcher);
- the profiles' own folders. A folder that's empty or new gets a small `.doppel-profile` marker;
- its Start menu shortcuts, plus desktop ones with `--desktop`. It never replaces a shortcut that isn't its own without asking;
- backups: `claude-code-sessions.bak-*` next to a profile's session list before `copy-sessions`, and `%USERPROFILE%\doppel-backups` for `backup`.

The installer also writes `%LOCALAPPDATA%\Programs\doppel` and adds it to your user PATH, keeping the PATH's `%VARIABLES%` as they are.

doppel doesn't contact the network (only the installer downloads) and doesn't need admin rights.

## Tests

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File windows\tests\run.ps1
```

The tests run doppel against a stand-in Claude in a throwaway folder, and check that the stand-in's "normal Claude" folders stay byte-for-byte unchanged. CI runs them on `windows-latest`.

[`check-windows.ps1`](check-windows.ps1) is the feasibility check that showed this approach works. Run it to test a new Claude version or Windows build.

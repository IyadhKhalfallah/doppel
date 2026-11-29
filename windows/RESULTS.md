# Windows check: results (29 Nov 2026)

**Verdict: the launcher plan works.** A second (and third) Claude runs next to the normal one, from its own data folder, with its package identity intact. Windows doppel needs no copy of the app: a profile can be just a shortcut.

Setup: Azure VM, Windows 11 Pro 25H2 (build 26200, x64), Claude 6.28899.6.0 MSIX installed with `Add-AppxProvisionedPackage` (signature checked: Anthropic, PBC). The check ran as a normal desktop user (auto-logon, limited token), with [`check-windows.ps1`](check-windows.ps1) 0.1.0 in `-NonInteractive` mode. Full report: [`report-win11-claude-6.28899.json`](report-win11-claude-6.28899.json).

| Launch method | Stayed open next to normal Claude | Package identity | Data in our folder | MSIX redirected it |
|---|---|---|---|---|
| Windows activation API (`ApplicationActivationManager`, AUMID `Claude_pzs8sxrjxfjjc!Claude`) | yes | yes | yes (32 items) | no |
| Exe directly (`WindowsApps\Claude_…\app\Claude.exe`) | yes | yes | yes | no |
| Execution alias (`claude-desktop.exe`) | yes | yes | yes | no |
| Two profiles at once (activation API) | both open, plus normal Claude | | | |

![Three Claude windows on the VM, each with its own first-run cookie banner](vm-three-claudes.png)

*Normal Claude plus two profiles. Each shows its own cookie banner, so each has separate storage. They share one taskbar icon.*

## What we learned about Claude on Windows

- **Package:** `Claude_pzs8sxrjxfjjc`, one MSIX with four apps: `Claude` (`app\Claude.exe`), `SshAskpass`, `SshProxy` and `MakeDataFolder` (`app\resources\claude-make-data-folder.exe`, a small Go helper from `github.com/anthropics/win32-data-folder`).
- **Execution aliases:** `claude-desktop.exe`, `claude-ssh-askpass.exe`, `claude-ssh-proxy.exe`, `claude-make-data-folder.exe`. The alias isn't `claude.exe`, so it doesn't clash with the Claude Code CLI.
- **Normal Claude's data folder:** `%LOCALAPPDATA%\Claude-Data\claude_pzs8sxrjxfjjc` (not `%APPDATA%\Claude`). The manifest declares `unvirtualizedResources`. doppel's `default` target and `copy-sessions` must read from there.
- **Links:** the package claims the `claude://` protocol, so sign-in links go to normal Claude, as on the Mac. Profiles must sign in with the email code.
- **Shared files:** running profiles changed only two small marker files in the package's `LocalCache\Roaming`: `.user-data-ids.claude_…` and `Claude\.user-data-left.claude_…`. They describe how the data folder was set up. Nothing else of the profiles landed in shared folders.

## doppel itself, on the same VM (29 Nov 2026)

- **Tests:** `tests/run.ps1` passed 102 of 102 as the desktop user, then 126 of 126 after the fixes from an independent review: link-safe purge, real-path checks, overlap checks, launcher checks and installer fixes.
- **Installer:** installed from a local copy with `install.ps1`. It kept the user PATH's `%USERPROFILE%` entries (still ExpandString), didn't add a second entry on a repeat run, didn't change the session's `$ErrorActionPreference`, and upgraded the profiles' launcher in place.
- **Real Claude:** `doppel create work --desktop` and `doppel create client-a --share-code-dir`, then each opened from its Start menu shortcut next to a running normal Claude. Checked from outside the processes:

| Process | Arguments | Package identity | `CLAUDE_CONFIG_DIR` in its environment |
|---|---|---|---|
| Normal Claude | none | yes | unset |
| Claude Work | `--user-data-dir=…\AppData\Local\Claude-Work` | yes | `…\.claude-work` |
| Claude Client A (shared) | `--user-data-dir=…\AppData\Local\Claude-Client-a` | yes | unset |

- `doppel list` showed all three running, and `doppel doctor` found no problems. The desktop shortcut shows Claude's logo with the profile's purple "W" badge.

![doppel profiles on the VM: three Claude windows and the badged "Claude Work" desktop shortcut](vm-doppel-profiles.png)

## Still open

- **`CLAUDE_CONFIG_DIR`:** it reaches the Claude process (see the table above). The open question is whether Claude Code inside the app uses it: that needs a signed-in Code tab.
- **Sign-in:** not tested. We didn't sign in, so a real email-code sign-in in a profile still has to be done once, by a person.
- **Taskbar:** all windows group under one Claude icon. A shortcut with its own AppUserModelID might separate them; to try.
- **Cowork in a profile:** not tested. It needs nested virtualization, which this VM size doesn't have.
- **Windows 10 and arm64:** not tested.

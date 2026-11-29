<p align="center">
  <a href="https://github.com/IyadhKhalfallah/doppel/releases/latest/download/Doppel.dmg"><img alt="Download latest version" src="https://img.shields.io/badge/Download_latest_version-Doppel.dmg-4F46E5?style=for-the-badge&logo=apple&logoColor=white"></a>
  <br>
  <sub>macOS 13+ · Apple silicon and Intel · <a href="https://github.com/IyadhKhalfallah/doppel/releases/latest">release notes</a></sub>
</p>

<p align="center"><b>Fastest:</b> install with one command in Terminal (no macOS security prompt):</p>

```bash
curl -fsSL https://raw.githubusercontent.com/IyadhKhalfallah/doppel/main/install.sh | bash
```

# doppel

**Run several Claude Desktop accounts side by side on macOS.** Work and personal, or one per client: each in its own app, all open at the same time.

> **On Windows?** There's a [Windows version (preview)](windows/README.md): one command to install, a Start menu entry per account.

[![CI](https://github.com/IyadhKhalfallah/doppel/actions/workflows/ci.yml/badge.svg)](https://github.com/IyadhKhalfallah/doppel/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-lightgrey)

<p align="center">
  <a href="https://github.com/IyadhKhalfallah/doppel/blob/main/docs/doppel-launch.mp4"><img src="docs/demo.gif" alt="Doppel demo: one Claude app per account, created in one click" width="760"></a>
  <br>
  <a href="https://github.com/IyadhKhalfallah/doppel/blob/main/docs/doppel-launch.mp4"><b>▶ Watch the full 1-minute video (with sound)</b></a>
</p>

doppel comes as a **desktop app** (Doppel.app) and a **command-line tool** (`doppel`). Both do the same things: the app runs the same tested script under the hood.

> [!IMPORTANT]
> doppel is an **unofficial** community tool. It is not made, endorsed or supported by Anthropic. It works by making a locally re-signed copy of the Claude app, which Anthropic doesn't support, so a Claude update can break it at any time. See [Using it responsibly](#using-it-responsibly).

---

## Why

Claude Desktop holds one signed-in account at a time. If you use different email addresses for work and personal projects, you have to sign out and back in to switch.

The usual workaround is `open -n Claude.app --args --user-data-dir=...`, and it doesn't hold up. Both windows come from the same app, so macOS treats them as one: sign-in links land in the wrong window, the two instances interfere with each other, and an auto-update relaunch drops the flag.

doppel fixes the root cause. Each profile is a **separate copy of Claude.app with its own identity**:

| | Your normal Claude | A doppel profile |
|---|---|---|
| App | `/Applications/Claude.app` (only read, never changed) | `~/Applications/Claude Work.app` (an APFS clone, almost no disk) |
| Bundle ID | `com.anthropic.claudefordesktop` | `com.anthropic.claudefordesktop.work` |
| Data (login, settings, connectors) | `~/Library/Application Support/Claude` | `~/Library/Application Support/Claude-Work` |
| Claude Code config | `~/.claude` | `~/.claude-work`, or shared with `~/.claude` if you choose |
| `claude://` sign-in links | handled here | not registered, so they can't land in the wrong app |

A tiny launcher inside each copy always passes the profile's folders, so the copy stays isolated however you open it: Dock, Spotlight or Finder.

## The desktop app

Doppel.app lets you:

- **Create profiles.** Name the app, choose whether to share your Claude Code setup, and optionally copy your Code sessions over.
- **Keep them updated.** When Claude updates itself, a banner offers **Update All**. Logins are kept.
- **See their health.** Each profile shows live checks: launcher, bundle name, signature, version, `claude://` links.
- **Toggle sharing** of `~/.claude` with a switch.
- **Copy Code sessions** between profiles, with worktree info if needed.
- **Adopt copies you made by hand** or with an older script. Doppel finds them and takes them over with one click, keeping their login.
- **Give each profile its own icon.** A coloured badge with its initials shows in the Dock, ⌘Tab and Spotlight, so you can tell your Claudes apart at a glance.
- **Keep profiles updated by itself.** When Claude updates, copies that aren't running are rebuilt in the background, and running ones as soon as you quit them. Turn it on at login and Doppel lives in the menu bar.
- **Update itself.** Doppel checks for new versions and installs them with one click (or automatically).
- **Back up, quit, open or remove** profiles, and open any of them from the menu bar.

![Doppel showing four profiles next to the normal Claude](docs/screenshot-profile.png)

![New Profile sheet](docs/screenshot-new-profile.png)

### Install the app

**Option A: one command (recommended).** Paste this into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/IyadhKhalfallah/doppel/main/install.sh | bash
```

It downloads the latest release, checks that it's a signed Doppel.app, copies it to Applications and opens it. Because Terminal downloads don't get macOS's quarantine mark, there's no security prompt. [Read the script](install.sh) first if you like; it's short. Run it again any time to reinstall.

**Option B: the DMG.**

1. **[Download the latest version](https://github.com/IyadhKhalfallah/doppel/releases/latest/download/Doppel.dmg)** (Doppel.dmg).
2. Open it and drag **Doppel** onto **Applications**, or just double-click Doppel: it offers to move itself to Applications, relaunches from there and ejects the disk.
3. The first time you open it, macOS blocks it (see below). This happens once.

#### "Doppel Not Opened": Apple could not verify…

Doppel is safe and open source, but it isn't notarized by Apple yet (that needs a paid Apple Developer account), so macOS blocks browser downloads of it on first launch. To open it:

1. Click **Done** (not Move to Trash).
2. Open **System Settings › Privacy & Security**, scroll down to *"Doppel" was blocked…* and click **Open Anyway**.
3. Enter your Mac password and click **Open**.

On recent macOS versions, right-click › Open no longer works for this; it has to go through System Settings. Prefer Terminal? `xattr -dr com.apple.quarantine /Applications/Doppel.app` does the same.

**Updates:** Doppel checks for new versions once a day and installs them with one click (**Doppel › Check for Updates…**). Versions before 0.3.0 can't update themselves, so install 0.3.0 once by hand.

Or build it yourself (needs Xcode):

```bash
git clone https://github.com/IyadhKhalfallah/doppel.git
cd doppel
make app                 # builds app/build/Doppel.app, a .zip and a .dmg
```

## The command-line tool

Requirements: macOS with Claude Desktop installed in `/Applications`. Nothing else: doppel is a single bash script that runs on the bash that ships with macOS.

```bash
git clone https://github.com/IyadhKhalfallah/doppel.git
cd doppel
make install            # installs to /usr/local/bin (use PREFIX=~/.local for no sudo)
```

Or just run `./doppel` from the clone. It's one file, so please [read it](doppel) before you run it.

```bash
doppel create work
doppel open work
```

## First sign-in

In the new window:

1. Choose **Continue with email** and **type the code** from the email. Don't click the link in the email, and don't use "Continue with Google": both finish through a `claude://` link that goes to your normal Claude.
2. If macOS asks about **"Claude Safe Storage"**, enter your Mac password and click **Always Allow**. This lets the copy read its encrypted storage. It doesn't change your normal Claude's data.
3. If Claude asks you to **"Sign in again to verify your device"**, do it the same way (email code). The copy counts as a new device.

Your normal Claude keeps running the whole time.

## Commands

| Command | What it does |
|---|---|
| `doppel create <name> [options]` | Make a new profile. Options: `--name "Claude Work"`, `--share-code-dir`, `--copy-sessions-from default\|<profile>`, `--color <colour>`, `--label XY`, `--data-dir <path>`, `--code-dir <path>`, `--bundle-id <id>` |
| `doppel list [--json]` | Show profiles, their folders, whether they're running and whether they need an update |
| `doppel open <name>` | Open a profile (`default` opens your normal Claude) |
| `doppel code <name> [args]` | Run the Claude Code CLI with that profile's config folder |
| `doppel share <name> on\|off` | Share `~/.claude` with your normal Claude, or stop sharing |
| `doppel style <name> [--color c] [--label XY]` | Change the profile's icon badge. Colours: indigo, blue, teal, green, orange, pink, purple, red, gray, or `none` for Claude's own icon |
| `doppel rebuild <name>… \| --all` | Refresh copies after Claude updates. Logins and data are kept |
| `doppel copy-sessions <from> <to> [--with-worktrees]` | Copy the Code tab's session list, e.g. `default work`. Backs up the target first and never overwrites |
| `doppel backup [<name>\|default]` | Back up a data folder to `~/doppel-backups` (skips the large Cowork VM image) |
| `doppel doctor [--fix] [--json]` | Check every copy for known problems and find copies doppel doesn't manage. `--fix` rebuilds broken ones |
| `doppel remove <name> [--purge]` | Delete a copy. `--purge` also deletes its local folders |

Add `-y` / `--yes` to skip confirmations. `--json` output is what the desktop app reads, and you can use it in your own scripts too.

## Shared or separate Claude Code folder

Each profile always has its **own app data folder** (login, settings, app state). That one can't be shared, because two running apps writing to the same folder would share one login and could corrupt files.

The **Claude Code folder** is your choice:

- **Separate** (default): the profile uses `~/.claude-<name>`. Its `CLAUDE.md` files, skills, settings and Code history stay apart from your other accounts, which suits a work/personal split.
- **Shared** (`--share-code-dir`, `doppel share <name> on`, or the switch in the app): the profile uses your normal `~/.claude`, so it sees the same history, skills and memory. Don't continue the *same* session in two apps at once, because both would write to the same history file. Different sessions at the same time are fine.

Your project folders are always shared: any profile can open any folder on your Mac.

## Moving your existing sessions over

- **Chats, Projects and cloud sessions** live on your account, so they show up as soon as you sign in.
- **Code sessions run in Terminal** live in `~/.claude`. With sharing on, Claude offers to import them.
- **Code sessions started from the desktop app** are listed inside the app's data folder. Copy them with `doppel copy-sessions default work` (quit the profile first) or the **Copy Sessions** button. Your normal Claude's folder is only read, the target's previous list is backed up first, and only sessions for the account signed in there will show.
- **Sessions with a git branch icon that won't open** after copying: copy again with `--with-worktrees` (or tick the option in the app).
- **Remote Control sessions** are tied to the install that started them. Open them from there, or start a new session on the same folder.

## After Claude updates

Copies don't update themselves, but Doppel does it for you: with **Update profiles automatically** on (the default), copies that aren't running are rebuilt in the background when Claude updates, and running ones as soon as you quit them. Turn on **Open Doppel at login** in Settings so this happens even when you haven't opened Doppel. Without the app, run:

```bash
doppel rebuild --all
```

The rebuild happens in a temporary folder. The old copy is replaced only if every step succeeds, and logins and data are kept. macOS may ask about "Claude Safe Storage" once more afterwards.

## Already made a copy by hand?

The app lists it under **Found on this Mac** and can adopt it with one click. `doppel doctor` also prints the exact command, for example:

```bash
doppel create work --name "Claude Work" --bundle-id com.anthropic.claudefordesktop.work \
  --data-dir "$HOME/Library/Application Support/Claude-Work" --share-code-dir
```

Adopting keeps the copy's bundle ID and data folder, so it stays signed in.

## What doppel touches

**It never writes to:**

- `/Applications/Claude.app`
- `~/Library/Application Support/Claude`
- `~/.claude`. It's only used when you turn sharing on, and then *Claude* reads and writes it just as your normal Claude does.

doppel refuses to proceed if you point any option at those paths, at your home folder, or at other folders that are far too broad. The test suite checks that your normal Claude's files stay byte-for-byte unchanged. doppel doesn't read or write Keychain items itself, and it doesn't contact the network.

**It creates:**

- `~/Applications/<App Name>.app`, the copy
- `~/Library/Application Support/Claude-<Name>`, the copy's data
- `~/.claude-<name>`, the copy's Claude Code config (unless shared)
- `~/.config/doppel/profiles/<name>.conf`, the profile settings
- `~/doppel-backups/`, only when you back up

## How it works

1. **Clone.** `cp -Rc` makes an APFS copy-on-write clone of Claude.app, which is instant and uses almost no extra disk.
1. **Badge.** It draws the profile's coloured badge onto Claude's icon with AppKit, using the JavaScript for Automation built into macOS (`osascript -l JavaScript`), so no developer tools are needed.
2. **Re-identify.** It sets a new `CFBundleIdentifier` and display name and removes the `claude://` URL scheme. `CFBundleName` stays as it is, because Electron finds its helper apps by that name and the copy crashes with *Unable to find helper app* if it changes.
3. **Launcher.** It adds `Contents/MacOS/doppel-launch` and makes it the bundle's executable. The launcher sets `CLAUDE_CONFIG_DIR` (or unsets it when sharing) and runs the real binary with `--user-data-dir=<profile folder>`.
4. **Re-sign.** Editing the bundle breaks Anthropic's signature, so doppel signs the copy ad hoc. It keeps the original entitlements (JIT, camera, microphone, virtualization…) and drops the few that only Anthropic's team ID may carry, because macOS kills the copy at launch otherwise.
5. **Register.** It registers the copy with LaunchServices so it shows up in Spotlight with its own Dock icon.

The desktop app is a small native SwiftUI app. It bundles the `doppel` script and runs it for every change, so the app and the CLI can't drift apart.

## Known limitations

- **Updates can break it.** Claude's internals (folder layout, signing, session format) are undocumented and change. Run `doppel doctor` and open an issue.
- **Cowork** may not work in profiles: it relies on a virtual machine and entitlements that may not survive local re-signing. Use your normal Claude for Cowork if it fails.
- **Sign-in with Google or Apple, and passkeys,** may not work in profiles. Use the email code.
- **Connectors** need to be connected again in each profile.
- **The menu bar says "Claude"** for every profile, because `CFBundleName` can't change. Finder, Spotlight, the Dock tooltip and Doppel show the profile name, and each profile's icon carries its badge.
- **Doppel.app isn't notarized** yet, so a browser download needs **Open Anyway** once; the [one-command installer](#install-the-app) avoids that.
- **Tested** end to end on Apple silicon with macOS 15. CI also runs the tests on Intel. Reports from Intel Macs and older macOS versions are welcome.

## Troubleshooting

Start with **Check Health** in the app, or:

```bash
doppel doctor
```

| Symptom | Fix |
|---|---|
| A profile bounces in the Dock and quits | **Update Now** / `doppel doctor --fix`. Usually it's out of date or its bundle name changed. To see the error, run its launcher in Terminal: `"$HOME/Applications/Claude Work.app/Contents/MacOS/doppel-launch"` |
| Normal Claude got signed out or switched accounts | A sign-in finished through a `claude://` link. Sign the normal app back in, and use the typed email code in profiles |
| A profile opened on the wrong account | Quit it, run `doppel doctor` and rebuild it. If that doesn't help, remove it with `--purge` and create it again |
| "Doppel Not Opened: Apple could not verify…" | See [the steps above](#doppel-not-opened-apple-could-not-verify), or install with the one-command installer |
| "Claude Work is damaged / can't be opened" | `doppel rebuild work` |
| A profile shows your personal Claude Code settings | Sharing is on. Turn it off with the switch or `doppel share work off` |

Still stuck? [Open an issue](https://github.com/IyadhKhalfallah/doppel/issues/new/choose) and include the output of `doppel doctor`.

## Uninstall

```bash
doppel remove <name> --purge        # for each profile (or Remove… in the app)
rm -rf ~/.config/doppel
make uninstall                      # the CLI, if you installed it
```

Then drag Doppel.app to the Trash. Your chats live on your accounts and aren't affected.

## Using it responsibly

- doppel is for people who **legitimately have more than one Claude account**, such as a personal one and one their employer gave them, and want both open. It doesn't create accounts, share accounts or get around usage limits, and you shouldn't use it to.
- Read [Anthropic's terms](https://www.anthropic.com/legal) for your plan.
- If one profile is a **work account**, check that your employer's IT policy allows running a modified copy of the app on your machine.
- "Claude" and "Anthropic" are trademarks of Anthropic. doppel is an independent project and isn't affiliated with them.

## Development

```bash
make lint      # shellcheck
make test      # CLI integration tests: a fake Claude.app in a throwaway HOME
make app       # build Doppel.app (universal), .zip and .dmg into app/build/
```

The tests never touch your real Claude, its data or LaunchServices. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE) © Iyadh Khalfallah

# doppel

**Run several Claude Desktop accounts side by side on macOS.** For example, a personal account and a work account, each in its own window, both open at the same time.

[![CI](https://github.com/IyadhKhalfallah/doppel/actions/workflows/ci.yml/badge.svg)](https://github.com/IyadhKhalfallah/doppel/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS](https://img.shields.io/badge/platform-macOS-lightgrey)

```bash
doppel create work          # makes "Claude Work" next to your normal Claude
doppel open work            # sign in with your other account
```

> [!IMPORTANT]
> doppel is an **unofficial** community tool. It is not made, endorsed or supported by Anthropic. A Claude update can break it at any time. See [Using it responsibly](#using-it-responsibly).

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

## Install

Requirements: macOS with Claude Desktop installed in `/Applications`. Nothing else: doppel is a single bash script that runs on the bash that ships with macOS.

```bash
git clone https://github.com/IyadhKhalfallah/doppel.git
cd doppel
make install            # installs to /usr/local/bin (use PREFIX=~/.local for no sudo)
```

Or just run `./doppel` from the clone. It's one file, so please [read it](doppel) before you run it.

## Quick start

```bash
doppel create work
```

Then open **Claude Work** from Spotlight (or run `doppel open work`) and sign in:

1. Choose **Continue with email** and **type the code** into the new window. Don't click the link in the email, because that opens your normal Claude.
2. If macOS asks whether *Claude Work* can access **"Claude Safe Storage"**, click **Allow**. This lets the copy use its own encrypted storage. It doesn't touch your normal Claude's data.

That's it. Both apps can now stay open side by side.

## Commands

| Command | What it does |
|---|---|
| `doppel create <name> [options]` | Make a new profile. Options: `--name "Claude Work"`, `--data-dir <path>`, `--code-dir <path>`, `--share-code-dir`, `--bundle-id <id>` |
| `doppel list` | Show profiles, their folders and whether they're running |
| `doppel open <name>` | Open a profile (`default` opens your normal Claude) |
| `doppel code <name> [args]` | Run the Claude Code CLI with that profile's config folder |
| `doppel share <name> on\|off` | Share `~/.claude` (CLAUDE.md, skills, settings) with your normal Claude, or stop sharing |
| `doppel rebuild <name>… \| --all` | Refresh copies after Claude updates. Logins and data are kept |
| `doppel copy-sessions <from> <to>` | Copy the Code tab's session list, e.g. `default work`. Backs up the target first and never overwrites |
| `doppel backup [<name>\|default]` | Back up a data folder to `~/doppel-backups` (skips the large Cowork VM image) |
| `doppel doctor [--fix]` | Check every copy for known problems. `--fix` rebuilds broken ones |
| `doppel remove <name> [--purge]` | Delete a copy. `--purge` also deletes its local folders |

Add `-y` / `--yes` to skip confirmations.

### After Claude updates

Copies don't update themselves. When your normal Claude updates, run:

```bash
doppel rebuild --all
```

The rebuild happens in a temporary folder. The old copy is replaced only if every step succeeds, and logins and data are kept. `doppel doctor` tells you when a copy is out of date.

### Sharing your Claude Code setup

By default each profile gets its own Claude Code folder (`~/.claude-<name>`), which keeps a work/personal split clean. If you want both apps to use the same `CLAUDE.md`, skills and settings:

```bash
doppel share work on        # or: doppel create work --share-code-dir
```

### Already made a copy by hand?

`doppel doctor` finds copies it doesn't manage. To adopt one and keep its login, quit it and point doppel at its data folder:

```bash
doppel create work --name "Claude Work" \
  --data-dir "$HOME/Library/Application Support/Claude-Work"
```

## What doppel touches

**It never writes to:**

- `/Applications/Claude.app`
- `~/Library/Application Support/Claude`
- `~/.claude`. It's only used when you choose `--share-code-dir`, and then the copy's Claude Code reads and writes it just as your normal Claude does.

doppel refuses to proceed if you point any option at those paths, and the test suite checks that they're byte-for-byte unchanged.

**It creates:**

- `~/Applications/<App Name>.app`, the copy
- `~/Library/Application Support/Claude-<Name>`, the copy's data
- `~/.claude-<name>`, the copy's Claude Code config (unless shared)
- `~/.config/doppel/profiles/<name>.conf`, the profile settings
- `~/doppel-backups/`, only when you run `doppel backup`

To undo everything: `doppel remove <name> --purge` for each profile, then delete `~/.config/doppel`. Your chats, Projects and memory live on your Claude account, not on your Mac, so none of this deletes them.

## How it works

1. **Clone.** `cp -Rc` makes an APFS copy-on-write clone of Claude.app, which is instant and uses almost no extra disk.
2. **Re-identify.** It sets a new `CFBundleIdentifier` and display name and removes the `claude://` URL scheme. `CFBundleName` stays as it is, because Electron finds its helper apps by that name and the copy crashes at launch if it changes.
3. **Launcher.** It adds `Contents/MacOS/doppel-launch` and makes it the bundle's executable. The launcher sets `CLAUDE_CONFIG_DIR` (or unsets it when sharing) and runs the real binary with `--user-data-dir=<profile folder>`.
4. **Re-sign.** Editing the bundle breaks Anthropic's signature, so doppel signs the copy ad hoc. It keeps the original entitlements (JIT, camera, microphone, virtualization…) and drops the few that only Anthropic's team ID may carry, because the kernel would kill the copy otherwise.
5. **Register.** It registers the copy with LaunchServices so it shows up in Spotlight with its own Dock icon.

## Known limitations

- **macOS only.** Tested end to end on Apple silicon with macOS 15; CI also runs the test suite on Intel. Real-world reports from Intel Macs and older macOS versions are welcome.
- **Sign-in:** use the emailed code. Google/Apple sign-in and email links come back through `claude://`, which goes to your normal Claude.
- **Keychain prompt:** expect one "Claude Safe Storage" prompt per copy, and possibly another after a rebuild.
- **No auto-update** in copies. Run `doppel rebuild --all` after Claude updates.
- **Some features may not work** in a copy if they depend on Anthropic's own signature (for example, anything tied to their team ID). Use your normal Claude for those.
- **Code sessions are per account.** `copy-sessions` copies the session list, but a conversation tied to one account may not open in the other.

## Troubleshooting

Start with:

```bash
doppel doctor
```

| Symptom | Fix |
|---|---|
| Copy bounces in the Dock and quits | `doppel doctor --fix`. Usually the copy is out of date or its bundle name changed |
| Normal Claude got signed out or switched account | You clicked an email link or used Google sign-in. Sign the normal app back in, then sign the copy in with the typed code |
| "Claude Work is damaged / can't be opened" | `doppel rebuild work` |
| Copy is on an old version | `doppel rebuild --all` |
| Copy shows your personal Claude Code settings | You're sharing `~/.claude`. Run `doppel share work off` |

Still stuck? [Open an issue](https://github.com/IyadhKhalfallah/doppel/issues/new/choose) and include the output of `doppel doctor`.

## Using it responsibly

- doppel is for people who **legitimately have more than one Claude account**, such as a personal one and one their employer gave them, and want both open. It doesn't create accounts, share accounts or get around usage limits, and you shouldn't use it to.
- Read [Anthropic's terms](https://www.anthropic.com/legal) for your plan.
- If one profile is a **work account**, check that your employer's IT policy allows running a modified copy of the app on your machine.
- "Claude" and "Anthropic" are trademarks of Anthropic. doppel is an independent project and isn't affiliated with them.

## Development

```bash
make lint      # shellcheck
make test      # integration tests: a fake Claude.app in a throwaway HOME
```

The tests never touch your real Claude, its data or LaunchServices. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE) © Iyadh Khalfallah

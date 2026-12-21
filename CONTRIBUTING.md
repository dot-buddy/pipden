# Contributing to pipden

Thanks for helping. Please read the first section before you start on a feature.

## What pipden is for

pipden is a small, fast terminal for people who have many things going at once. It shows which tab needs you, gets you there, and brings everything back after a restart. Claude Code sessions get the most from it: their state, their questions, their conversations after a restart. It stays small on purpose.

Welcome:

- Bug fixes
- Clearer ways to see what sessions are doing
- Speed, memory, accessibility, translations
- Better behaviour with shells, keyboards and input methods we do not use ourselves

Out of scope:

- Splits beyond two tabs side by side, pinned items, a command palette, a built-in browser or editor
- Chat features, calls to an AI service, answering or approving things for an agent
- Accounts, sync, statistics, anything else that uses the network
- Intel Macs, macOS 14 and earlier

Not sure? Open an issue before you write code.

## Build

You need an Apple silicon Mac with macOS 15 or later, Xcode 26 or later, and about 5 GB of space for the engine.

```bash
brew install zig@0.16
xcodebuild -downloadComponent MetalToolchain
./scripts/engine.sh        # once: gets and builds the terminal engine, about 15 minutes
./scripts/build.sh         # dist/pipden.app
```

`./scripts/install.sh` builds and puts the app in `~/Applications`. If pipden is running and you work in it, use `./scripts/update.sh`: it waits until every session is idle, swaps the app and reopens everything.

Without a certificate the build is signed ad-hoc, and macOS asks for permissions again after every build. `./scripts/make-signing.sh` creates a certificate for your Mac, once, in its own keychain.

## Test

```bash
python3 -I tests/smoke.py dist/pipden.app     # launches a copy in the background and uses it
python3 -I tests/update.py dist/pipden.app    # the updater, against a stand-in for GitHub
```

Both use a temporary home folder, so they touch neither your own pipden nor your Claude sessions, and they do not take the focus. CI runs them on every pull request. `pipden debug '{"do":"…"}'` is what they use to press keys and read dialogs (`Sources/pipden/App/Debug.swift`). Release builds do not have it.

## Code

| Folder | What it does |
|---|---|
| `Sources/pipden/App` | Launch, menus, windows, notifications, settings, updates |
| `Sources/pipden/Engine` | The connection to the terminal engine: keys, input methods, mouse, clipboard, links |
| `Sources/pipden/Store` | Windows, workspaces and tabs, and saving them |
| `Sources/pipden/Claude` | Reading the state of Claude Code sessions and resuming them |
| `Sources/pipden/Control`, `Sources/pipden-cli` | The socket and the `pipden` command |
| `Sources/pipden/UI` | Sidebar, tab bar, the character |
| `patches` | What we change in the engine |

- Swift and AppKit, no packages. [DESIGN.md](DESIGN.md) (Korean) has the reasons behind decisions.
- Code and comments are in English. Text on screen goes through `L("…")`; the English sentence is the key for translations.
- A comment says why, not what.
- Never save or log what is on screen.

## Pull requests

One change each. Describe what a user will notice, and add a line to `CHANGELOG.md` under the next version. A change to what the app runs, reads or accepts needs a sentence on its security impact. A bot comment points out things that look off; they are hints. Your work is released under the [MIT License](LICENSE). Art in `art/` is CC BY-NC 4.0 and belongs to [Dot Buddy](https://github.com/dot-buddy/characters); please propose changes to it there.

## Releasing (maintainer)

1. Set `VERSION`, write its section in `CHANGELOG.md`, commit, wait for CI.
2. `git tag v$(cat VERSION) && git push origin v$(cat VERSION)`
3. Approve the `release` environment when the run asks for it. The run then signs, publishes, and installs the result once with `install.sh`.

The environment holds `SIGNING_P12`, `SIGNING_P12_PASSWORD`, `UPDATE_SIGNING_KEY` and `UPDATE_SIGNING_KEY_OLD`. Installed copies accept only these, so they must never be lost. The certificate never changes. The update key was replaced once, in 0.1.3: newer versions read `<zip>.sig2`, older ones `<zip>.sig`, made with the old key. To replace it again, do the same with another file name.

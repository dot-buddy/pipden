<p align="center"><img src="docs/media/icon.png" alt="" width="112"></p>

<h1 align="center">pipden</h1>

<p align="center">English | <a href="README.ko.md">한국어</a></p>

**A small macOS terminal for people who keep many Claude Code sessions open.**

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/window-dark.png">
    <img src="docs/media/window-light.png" alt="A pipden window: workspaces on the left with the state of their sessions, tabs at the top, a terminal" width="860">
  </picture>
</p>

- **See who needs you.** Each workspace and tab shows whether its Claude is running, asking or idle. No hooks and no setup: pipden reads the state Claude Code itself keeps.
- **Nothing is lost.** Quit, crash, reboot: windows, tabs, folders and Claude conversations come back. Closed something by mistake? ⌘⇧T, and the conversation continues.
- **Get told, then get there.** A notification when a session finishes or asks. Click it to land on that tab.
- **Fast.** The engine is [Ghostty](https://ghostty.org)'s, drawn on the GPU. The app is native Swift without packages.
- **Scriptable.** `pipden new-tab`, `pipden send`, `pipden read-screen` and more, from any tab.
- **Quiet.** No account, no statistics. The only connection is the update check, and it asks first.

## Install

You need an Apple silicon Mac with macOS 15 or later.

```bash
curl -fsSL https://raw.githubusercontent.com/dot-buddy/pipden/main/install.sh | bash
```

This puts pipden in `~/Applications` after checking its signature ([what the script does](install.sh)). It does not ask for a password.

pipden is signed, but not notarized by Apple. If you download the zip from [Releases](https://github.com/dot-buddy/pipden/releases) with a browser instead, macOS blocks the first launch: open **System Settings > Privacy & Security** and choose **Open Anyway**. The command above does not need this.

On the first launch pipden asks whether it may keep itself up to date. It installs a new version only while every session is idle and you are away, or when you quit. If the new version does not start, the previous one comes back.

### Permissions

macOS treats programs in a tab as pipden. The first time one of them wants your Documents folder, the microphone and so on, macOS asks in pipden's name. To avoid being asked folder by folder, give pipden **Full Disk Access** in System Settings > Privacy & Security. Everything you run in pipden then has it too.

## Keys

| | |
|---|---|
| ⌘N, ⌘T, ⌘⇧N | New workspace, tab, window |
| ⌘1 … ⌃1 … | Go to a workspace, a tab. Hold ⌘ or ⌃ to see the numbers; from the tenth on, type both digits |
| ⌘⇧U | Go to the next tab with something unread |
| ⌘W, ⌘⇧W | Close the tab, the workspace |
| ⌘⇧T | Reopen what you closed last |
| ⌘⇧R | Rename the workspace |
| ⌘F, ⌘K, ⌘B | Find, clear, sidebar |
| ⌘-click | Open a link or file |

Drag workspaces to reorder them, and drop a tab on a workspace to move it there. Right-click a workspace for colours.

## Settings

⌘, has the themes, the character in the sidebar and a few switches. Fonts and shortcuts are in `~/.config/pipden/config.ghostty`, in [Ghostty's format](https://ghostty.org/docs/config): **Open Config File…** creates it, ⌘⇧, reloads it.

Usage limits, subagent counts and the account can be shown too, if a hook or status line writes them: [docs/integrations.md](docs/integrations.md).

## The command

Every tab has `pipden` in its `PATH`. `pipden help` lists everything.

```bash
pipden list                                        # workspaces, tabs, session states
pipden new-workspace --name api --cwd ~/code/api --command claude
pipden send --surface surface:5 'npm test\n'
pipden read-screen --surface surface:5 --lines 20
```

It works only in pipden's own tabs. To use it from other terminals, tmux or background jobs, turn on **Let programs outside pipden control it** in Settings. [SECURITY.md](SECURITY.md) says why.

## Good to know

- A reply that Claude is in the middle of, and programs running in a shell, end when pipden quits. The conversation comes back, the program does not.
- Split panes are left out on purpose.
- The screen is in English. Input methods such as Korean and Japanese work in the terminal.

## Uninstall

Quit pipden, move `~/Applications/pipden.app` to the Trash, then:

```bash
rm -rf ~/Library/Application\ Support/pipden ~/.config/pipden
rm -f ~/.local/bin/pipden                                  # if you linked it
defaults delete io.github.doldoldol21.pipden 2>/dev/null
tccutil reset All io.github.doldoldol21.pipden             # forgets the permissions
```

Your Claude conversations are in `~/.claude` and stay. `claude --resume` finds them in any terminal.

## Help and contributing

Bugs and ideas go to [Issues](https://github.com/dot-buddy/pipden/issues), security problems [here](SECURITY.md). To build it yourself, see [CONTRIBUTING.md](CONTRIBUTING.md).

pipden is an independent project. It is not made or endorsed by Anthropic or the Ghostty project.

The code is under the [MIT License](LICENSE). The character and the icon are from [Dot Buddy](https://github.com/doldoldol21/dot-buddy), [CC BY-NC 4.0](art/LICENSE-dot-buddy.md): do not sell them or use them in something you sell. Other people's work in pipden is listed in [NOTICE.md](NOTICE.md).

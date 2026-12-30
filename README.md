<p align="center"><img src="docs/media/icon.png" alt="" width="112"></p>

<h1 align="center">pipden</h1>

<p align="center">English | <a href="README.ko.md">한국어</a></p>

**Twenty tabs open, one of them waiting for you. See which.**

pipden is a small, fast macOS terminal for people who have many things going at once. Quit it or restart the Mac, and your windows and tabs come back. If you use Claude Code or Codex, it also shows which session is working and which one needs you, and it brings the conversations back too.

Pip lives at the bottom of the sidebar and is the first to tell you when someone is waiting. Hence the name: pipden, Pip's den.

<p align="center"><img src="docs/media/demo.gif" alt="A session in another workspace asks something and Pip shows it; ⌘2 goes there; after quitting and opening pipden again, the tabs and conversations are back" width="860"></p>

## In any shell

- **Your place is kept.** Quit, crash, reboot: windows, workspaces, tabs and their folders come back. Closed something by mistake? ⌘⇧T.
- **Everything in reach.** Workspaces on the left, tabs at the top, each with a number. Hold ⌘ or ⌃ to see it. Drag to reorder, colour what matters.
- **Fast.** The engine is [Ghostty](https://ghostty.org)'s, drawn on the GPU. The app is native Swift without packages.
- **Scriptable.** `pipden new-tab`, `pipden send`, `pipden read-screen` and more, from any tab.
- **Quiet.** No account, no statistics. The only connection is the update check, and it asks first.

## With Claude Code and Codex

- **See who needs you.** Each workspace and tab shows whether its Claude or Codex is running, asking or idle, and a tab carries the tool's logo in front of its name. No hooks and no setup: pipden reads the state Claude Code keeps and the state Codex reports to the terminal.
- **Get told, then get there.** A notification when a session finishes or asks. Click it to land on that tab.
- **Conversations continue.** After a restart, or when you reopen a closed tab, Claude or Codex picks up the same conversation.
- **Limits in sight.** How much of the 5-hour and weekly limits Codex has used, at the bottom of the sidebar. Claude's too, with a status line that passes them on ([docs/integrations.md](docs/integrations.md)).

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/window-dark.png">
    <img src="docs/media/window-light.png" alt="A pipden window: workspaces on the left with the state of their sessions, tabs at the top, a terminal" width="860">
  </picture>
</p>

## Install

You need an Apple silicon Mac with macOS 15 or later.

```bash
curl -fsSL https://raw.githubusercontent.com/dot-buddy/pipden/main/install.sh | bash
```

This puts pipden in `~/Applications` after checking its signature ([what the script does](install.sh)). It does not ask for a password.

pipden is signed, but not notarized by Apple. If you download the zip from [Releases](https://github.com/dot-buddy/pipden/releases) with a browser instead, macOS blocks the first launch: open **System Settings > Privacy & Security** and choose **Open Anyway**. The command above does not need this.

On the first launch pipden asks whether it may keep itself up to date. It installs a new version only while every session is idle and you are away, or when you quit. To have it right away, click **Update available** above Pip. If the new version does not start, the previous one comes back.

### Homebrew

```bash
brew install --cask doldoldol21/tap/pipden
```

Homebrew marks what it downloads as coming from the internet, so the first launch needs **Open Anyway** as above. To let Homebrew take over a pipden you installed with the first command:

```bash
brew install --cask --adopt --appdir=~/Applications doldoldol21/tap/pipden
```

### Permissions

macOS treats programs in a tab as pipden. The first time one of them wants your Documents folder, the microphone and so on, macOS asks in pipden's name. To avoid being asked folder by folder, give pipden **Full Disk Access** in System Settings > Privacy & Security. Everything you run in pipden then has it too.

## Keys

| | |
|---|---|
| ⌘N, ⌘T, ⌘⇧N | New workspace, tab, window |
| ⌘1 … ⌃1 … | Go to a workspace, a tab. Hold ⌘ or ⌃ to see the numbers; from the tenth on, type both digits |
| ⌘⇧U | Go to the next tab with something unread |
| ⌘D | Open a tab beside this one. Drag the line between them to share the width |
| ⌘⇧D | Unsplit: both tabs stay open, shown one at a time again |
| ⌘⌥←, ⌘⌥→ | Go to the left or right one of two side by side |
| ⌘W, ⌘⇧W | Close the tab, the workspace |
| ⌘⇧T | Reopen what you closed last |
| ⌘⇧R | Rename the workspace |
| ⌘F, ⌘K, ⌘B | Find, clear, sidebar |
| ⌘-click | Open a link, a file, or a picture (such as Claude Code's thumbnails) in its app. With ⌥ too, show it in Finder |

Drag workspaces to reorder them, and drop a tab on a workspace to move it there. Drop a tab on the left or right half of the terminal to show it beside the one there; drag it away in the tab bar to separate them. Right-click a workspace for colours.

## Settings

⌘, has the themes, the character in the sidebar, the icons in tabs (the tools' logos or Dot Buddy icons) and a few switches, such as which usage to show. Fonts and shortcuts are in `~/.config/pipden/config.ghostty`, in [Ghostty's format](https://ghostty.org/docs/config): **Open Config File…** creates it, ⌘⇧, reloads it.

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

- A reply that Claude or Codex is in the middle of, and programs running in a shell, end when pipden quits. The conversation comes back, the program does not, except `caffeinate` and `pmset noidle`: they start again in their tab. To add your own, such as `tail -f` or `npm run dev`, write the start of the command line in `~/.config/pipden/restart`, one per line.
- Two tabs side by side is as far as splitting goes: no top and bottom, no third.
- The screen is in English. Input methods such as Korean and Japanese work in the terminal.

## Uninstall

Quit pipden, move `~/Applications/pipden.app` to the Trash, then:

```bash
rm -rf ~/Library/Application\ Support/pipden ~/.config/pipden
rm -f ~/.local/bin/pipden                                  # if you linked it
defaults delete io.github.doldoldol21.pipden 2>/dev/null
tccutil reset All io.github.doldoldol21.pipden             # forgets the permissions
```

Your Claude conversations are in `~/.claude`, Codex's in `~/.codex`, and they stay. `claude --resume` and `codex resume` find them in any terminal.

## Help and contributing

Bugs and ideas go to [Issues](https://github.com/dot-buddy/pipden/issues), security problems [here](SECURITY.md). To build it yourself, see [CONTRIBUTING.md](CONTRIBUTING.md).

pipden is an independent project. It is not made or endorsed by Anthropic, OpenAI or the Ghostty project. The Claude and Codex logos in tabs are their owners' trademarks.

The code is under the [MIT License](LICENSE). The character and the icon are from [Dot Buddy](https://github.com/dot-buddy/dot-buddy), [CC BY-NC 4.0](art/LICENSE-dot-buddy.md): do not sell them or use them in something you sell. Other people's work in pipden is listed in [NOTICE.md](NOTICE.md).

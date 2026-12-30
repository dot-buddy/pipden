# Changelog

What a user will notice, newest first. The section of a version becomes its release notes.

## 0.1.14

- Codex in a tab is followed like Claude Code: the tab and its workspace show whether it is running, waiting for your approval or idle, the tab is named after the conversation, and a notification comes when it finishes (with the start of its reply) or asks. Codex reports this to the terminal itself, so there is nothing to set up
- Codex conversations come back too. After a restart, or when a closed tab is reopened with ⇧⌘T, the tab runs `codex resume` with the same conversation, folder and options such as `--sandbox`
- A Claude or Codex tab has the tool's logo in front of its name. Settings → Tab icons shows Dot Buddy icons instead
- The bottom of the sidebar shows Codex's 5-hour and weekly limits under Claude's. Settings has a switch for each
- Two Codex tabs side by side (⌘D) in the same folder each keep their own conversation, even when given work at the same moment

## 0.1.13

- The underline under a link now reaches its end when the link has Korean or other wide letters in it, as in a file named 구성도.png. Before, it stopped at the first such letter, though a click opened the whole link

## 0.1.12

- Updating can no longer take pipden back to an older version. A copy that had an update waiting would install it when it quit, even if a newer pipden had been installed in the meantime with brew or the installer

## 0.1.11

- A tab whose Claude moved its conversation to a background job shows the job's state. Before, it stayed Running after the work was done. Reopening the tab, after a restart or with ⇧⌘T, also brings back the conversation as it is now instead of as it was before the move

## 0.1.10

- Full-screen programs run with `sudo` work in pipden tabs, such as `sudo top` or `sudo nano`. Before, they stopped with "unknown terminal type", because root does not know the name xterm-ghostty. sudo now gets `TERM=xterm-256color`; the tab itself keeps its own

## 0.1.9

- `ssh` works again in pipden tabs. Since 0.1.5 it stopped with "no such file or directory: …/Helpers/ghostty", and so did anything that runs ssh, such as `ssh -G` in scripts. The remote side gets `TERM=xterm-256color`, which servers know

## 0.1.8

- Other apps can bring up a tab: `pipden select-tab --surface ID` or `--tty ttys003` works from outside pipden even while "Let programs outside pipden control it" is off. It only switches to the tab it names; every other command from outside still needs that setting

## 0.1.7

- Links in Claude Code's answers open the right address when Korean or punctuation follows them, such as `(https://…/A-1)와,`, `"https://…"라고` or `https://…/x…`. Before, the extra characters went into the address
- A long file path that Claude Code breaks over two lines opens whole with ⌘-click on either line
- macOS no longer offers "Fill code from Mail" above the terminal

## 0.1.6

- ⌘-click opens links and file paths in Claude Code and other programs that use the mouse, such as vim and tmux. Before, the click went to the program and nothing opened

## 0.1.5

- Two tabs side by side: ⌘D opens one beside the current tab, or drop a tab on the left or right half of the terminal. Drag the line between them to share the width, ⌘⌥← and ⌘⌥→ to move between them, ⌘⇧D to unsplit. They stay together after a restart
- `pipden new-tab --beside right` opens a tab beside the current one from a script, for example `--command k9s`
- Prompts that fill the whole line, such as Powerlevel10k, no longer pile up broken copies when a terminal gets narrower or wider
- The terminal engine is now the latest Ghostty itself instead of a fork, and is checked against new Ghostty every week
- `pipden version` prints the installed version, also while the app is closed
- About shows only the link to the project
- A tab running `caffeinate` (or `pmset noidle`) no longer loses it when pipden updates itself or quits: the command starts again in that tab. List more commands like this in `~/.config/pipden/restart`, such as `tail -f`
- `caffeinate` started at the prompt counts as a running program, so closing its tab asks first. The ones Claude starts for itself still do not

## 0.1.4

- ⌘-click on a picture in the terminal, such as a thumbnail in Claude Code, opens it in your image app (with ⌥, in Finder)
- The "Close" that × turns into goes back to × after 4 seconds, or when you click or type anywhere else

## 0.1.3

- ⌘⌥-click shows a file or folder in Finder, and so does "Show in Finder" in the right-click menu
- A folder followed by Korean ("…/src/ 에 있어요") is a link up to the folder, and opens
- Updates are signed with a new key. Every earlier version can still update to this one

## 0.1.2

- When a new version is ready, a bubble above the character in the sidebar says so. Click it to install
- A long list of workspaces scrolls to the one you go to

## 0.1.1

- ⌘-click opens the right page for links copied from Slack, `<address|text>`, when Claude Code takes the text for part of the address

## 0.1.0

The first public version.

- Workspaces in a sidebar, each with its own tabs. Names, order and colours are yours to set
- Every Claude Code session shows whether it is running, asking or idle, without hooks
- A notification when a session finishes or asks; click it to go to that tab
- After a restart, a crash or a reboot, windows, tabs, folders and Claude conversations come back
- Reopen a closed tab, workspace or window with ⌘⇧T, the Claude conversation included
- The `pipden` command controls all of it from a shell
- 590 terminal themes, light and dark
- Updates itself while you are away, if you want it to

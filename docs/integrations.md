# Files other programs can write for pipden

pipden sees by itself whether a Claude Code or Codex session is running, asking or idle, and reads Codex's usage limits from its own records. Three more things in the sidebar come from files that your own hooks or status line may write. Without them those parts are simply not shown. Files over 1 MB are ignored.

A tab has `PIPDEN_TAB_ID`, `PIPDEN_WORKSPACE_ID` and `PIPDEN_STATUS_V1` in its environment, and the `pipden` command in `PATH` (`pipden help`).

## Usage limits

`~/.local/state/pipden-usage/usage.json`

```json
{"5h": 42, "7d": 18, "r5": 1766000000, "r7": 1766400000}
```

Percent used, and when each window resets (seconds since 1970). Leave out a window your account does not have. Claude Code passes these numbers to a status line command as `rate_limits`. These are Claude's; Codex's need no file.

## Subagents and background shells

`~/.local/state/pipden-usage/sub/<PIPDEN_WORKSPACE_ID>/<any name>` and `…/bg/<PIPDEN_WORKSPACE_ID>/<any name>`

One file per subagent or background shell, containing the process id of its Claude. Create it in a `SubagentStart` hook and delete it in `SubagentStop`. Files of a Claude that has ended do not count.

## Account

`$PIPDEN_STATUS_V1/<Claude process id>.json`

```json
{"session": "<session id>", "email": "you@example.com", "org": "Example"}
```

Write it from a status line command, to a temporary file in the same folder first and then rename it. `session` must be the current session id, or the file is ignored. `$PIPDEN_STATUS_V1/<tty>.tab` exists for terminals that pipden draws.

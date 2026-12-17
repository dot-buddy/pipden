# Security policy

## Reporting a problem

Please report security problems privately: open the **Security** tab of this repository and choose **Report a vulnerability** (<https://github.com/dot-buddy/pipden/security/advisories/new>). Do not open a public issue. Include the version (pipden menu > About pipden), your macOS version and the steps. This is a spare-time project; expect an answer within a week. Only the latest release is supported.

## What to know when you judge a report

pipden runs as you, without elevated rights.

**Programs in a tab have pipden's permissions.** macOS judges the files, microphone and so on that a program in a tab uses as pipden's. If you give pipden Full Disk Access, everything you run in it has Full Disk Access. This is how every terminal works.

**Control from outside.** The `pipden` command talks to the app through a socket that only your user can open. The app accepts commands from programs that were started in one of its tabs. Anything else is refused unless you turn on *Let programs outside pipden control it* in Settings, because it could otherwise run commands with the permissions you gave pipden. A way around this check is a vulnerability.

**What a program can do by printing text.** Text on screen can come from anywhere, so:

- A program that wants to read or change the clipboard has to be allowed each time.
- Pasting or dropping several lines asks first.
- ⌘-click opens web and mail addresses and existing files. Something that would run when opened (an app, a `.command` file, an installer, anything that opens in a terminal) is only shown in the Finder. Other kinds of address ask first. While ⌘ is held, the real address is shown at the bottom left.

**What it reads.** `sessions/*.json` and the transcripts of your own sessions in `~/.claude` (or `CLAUDE_CONFIG_DIR`), to show their state, quote the last reply in a notification and resume them. It writes nothing there.

**What it keeps.** Names, folders and session ids of your tabs in `~/Library/Application Support/pipden`, readable only by you. Terminal contents are never saved. Unsent text in a Claude prompt is kept when the app restarts for an update and deleted once it is typed back or its tab is closed.

**Network.** Nothing, except the update check. If you turn it on, pipden asks github.com for the latest release once a day and sends its version.

## Releases and updates

- Releases are built by GitHub Actions from a tagged commit. The build has no access to keys. Signing is a separate step that waits for the maintainer's approval.
- The app is signed with a fixed certificate we made ourselves. It is **not notarized by Apple**. `install.sh` checks that certificate before it installs anything; you can check a copy yourself with `./install.sh --check /path/to/pipden.app`.
- The download carries an Ed25519 signature. The app holds the public key (`Sources/pipden/App/Release.swift`) and refuses an update whose signature, bundle id, version or code signature does not match.
- If you would rather not trust a downloaded app, build it yourself: see [CONTRIBUTING.md](CONTRIBUTING.md).

#!/bin/bash
# Puts the built app in ~/Applications and links the pipden command into ~/.local/bin. Does not touch a running pipden.
set -euo pipefail
cd "$(dirname "$0")/.."
DEST="${PIPDEN_DEST:-$HOME/Applications/pipden.app}"   # PIPDEN_DEST: install location for rehearsals. The command is not linked.
# It is deleted below, so make sure it is a pipden.
case "$DEST" in *.app) ;; *) echo "PIPDEN_DEST must be the path of an app: $DEST" >&2; exit 1 ;; esac
[ ! -e "$DEST" ] || [ -x "$DEST/Contents/MacOS/pipden" ] || { echo "$DEST exists and is not pipden." >&2; exit 1; }
if pgrep -a -f "$DEST/Contents/MacOS/pipden" >/dev/null; then echo "pipden is running. Quit it and try again." >&2; exit 1; fi
# pgrep leaves out its own ancestors. Called from a tab it would miss the running pipden, hence -a.
# PIPDEN_FROM: use an app that is already built (update.sh does this).
[ -n "${PIPDEN_FROM:-}" ] || ./scripts/build.sh
mkdir -p "$(dirname "$DEST")" "$HOME/.local/bin"
# Move it: a copy left in dist may be the one Spotlight opens. Delete the old version only after the new one is fully in place next to it.
rm -rf "$DEST.new"
mv "${PIPDEN_FROM:-dist/pipden.app}" "$DEST.new"
rm -rf "$DEST"
mv "$DEST.new" "$DEST"
# Tell macOS about the new icon and version. The Dock kept the empty icon from before we had one (2026-12-16).
[ -n "${PIPDEN_DEST:-}" ] || /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST" || true
[ -n "${PIPDEN_DEST:-}" ] || ln -sf "$DEST/Contents/Helpers/pipden" "$HOME/.local/bin/pipden"
echo "installed: $DEST"

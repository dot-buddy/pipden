#!/bin/bash
# Installs pipden, or updates it if it is not running:
#   curl -fsSL https://raw.githubusercontent.com/dot-buddy/pipden/main/install.sh | bash
#
# Downloads the latest release, checks that we signed it, and puts pipden.app in ~/Applications. It never asks for a password.
# pipden is not notarized by Apple. A file downloaded with curl is not marked as "from the internet", so macOS opens it without a detour through System Settings.
#
# Options (environment variables):
#   PIPDEN_DEST=/Applications   another folder (default ~/Applications)
#   PIPDEN_CLI=1                also link the pipden command into ~/.local/bin (tabs have it anyway)
#   PIPDEN_NO_OPEN=1            do not open the app at the end
# install.sh --check <app>      only check who signed an app
set -euo pipefail

REPO="https://github.com/dot-buddy/pipden"
ID="io.github.doldoldol21.pipden"
SIGNER="6ee1f22f089f3dd006d5f926830fd0f6ca12935b"   # SHA-1 of the certificate "pipden release signing"

die() { printf 'pipden install: %s\n' "$*" >&2; exit 1; }
signed() { codesign --verify --deep --strict -R="identifier \"$ID\" and certificate leaf = H\"$SIGNER\"" "$1"; }

main() {
  if [ "${1:-}" = --check ]; then signed "$2" || die "$2 is not signed by us."; exit 0; fi
  [ "$(uname -s)" = Darwin ] || die "pipden is a macOS app."
  [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] || die "an Apple silicon Mac is required."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || die "macOS 15 or later is required (this Mac has $(sw_vers -productVersion))."

  DEST="${PIPDEN_DEST:-$HOME/Applications}"; APP="$DEST/pipden.app"
  [ ! -e "$APP" ] || [ "$(plutil -extract CFBundleExecutable raw "$APP/Contents/Info.plist" 2>/dev/null)" = pipden ] || die "$APP exists and is not pipden."
  # Replacing a running terminal would end everything in it. -a: pgrep leaves out its own ancestors, and this may run in a pipden tab.
  if pgrep -a -f "^$APP/Contents/MacOS/pipden" >/dev/null; then
    die "pipden is running. Use Check for Updates in the pipden menu, or quit it and run this from another terminal."
  fi

  # The latest version, from where /releases/latest leads (the API has a rate limit per network).
  TAG="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "$REPO/releases/latest" | sed -n 's#.*/releases/tag/##p')"
  [ -n "$TAG" ] || die "could not find the latest release."
  VERSION="${TAG#v}"
  if signed "$APP" 2>/dev/null && [ "$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")" = "$VERSION" ]; then
    echo "pipden $VERSION is already installed in $DEST."
  else
    TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
    echo "Downloading pipden $VERSION ..."   # ASCII: the bash of macOS (3.2) takes the bytes of "…" for part of the name
    curl -fL --progress-bar -o "$TMP/pipden.zip" "$REPO/releases/download/$TAG/pipden-$VERSION.zip" || die "the download failed."
    ditto -x -k "$TMP/pipden.zip" "$TMP/new"
    signed "$TMP/new/pipden.app" || die "the download is not signed by us. Nothing was installed."
    mkdir -p "$DEST"
    if [ -e "$APP" ]; then mv "$APP" "$HOME/.Trash/pipden $(date +%Y%m%d-%H%M%S).app"; fi
    mv "$TMP/new/pipden.app" "$APP"
    echo "Installed pipden $VERSION in $DEST."
  fi
  if [ "${PIPDEN_CLI:-}" = 1 ]; then mkdir -p "$HOME/.local/bin"; ln -sf "$APP/Contents/Helpers/pipden" "$HOME/.local/bin/pipden"; fi
  [ "${PIPDEN_NO_OPEN:-}" = 1 ] || open "$APP"
}
main "$@"   # last line: a download that breaks off in the middle runs nothing

#!/bin/bash
# Signs an app built by build.sh. With the fixed certificate if this Mac has one (permissions granted to pipden survive the next build), otherwise ad-hoc.
# The certificate: scripts/make-signing.sh. Usage: scripts/sign.sh <app>
set -euo pipefail
APP="$1"; S="$HOME/.local/share/pipden-sign"
SIGN=(--sign -)
if [ -e "$S/pipden.keychain-db" ]; then
  security unlock-keychain -p "$(cat "$S/password")" "$S/pipden.keychain-db"
  NAME="pipden release signing"; security find-certificate -c "$NAME" "$S/pipden.keychain-db" >/dev/null 2>&1 || NAME="pipden local signing"
  SIGN=(--sign "$NAME" --keychain "$S/pipden.keychain-db")
fi
codesign --force "${SIGN[@]}" "$APP/Contents/Helpers/pipden"
codesign --force "${SIGN[@]}" "$APP"

#!/bin/zsh
# Makes art/pipden.icns from the original icon (1024 PNG).
# Usage: scripts/icon.sh ~/personal/dot-buddy-characters/design/apps/pipden/icon-1024.png
set -euo pipefail
src=${1:?path to the original PNG}
out=${0:A:h:h}/art/pipden.icns
tmp=$(mktemp -d); trap 'rm -rf $tmp' EXIT
set=$tmp/pipden.iconset; mkdir $set
# Leave out 16 and 32: macOS puts a grey frame around only the small ones (2026-12-16). Without them it scales the large ones down.
for s in 128 256 512; do
  sips -z $s $s $src --out $set/icon_${s}x$s.png >/dev/null
  sips -z $((s * 2)) $((s * 2)) $src --out $set/icon_${s}x$s@2x.png >/dev/null
done
iconutil -c icns -o $out $set
print $out

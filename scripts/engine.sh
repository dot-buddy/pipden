#!/bin/bash
# Gets and builds the terminal engine into vendor/ghostty. Once per Mac, or after changing ENGINE or the patch. Downloads about 1 GB of source packages.
# Needs: Xcode with the Metal toolchain (xcodebuild -downloadComponent MetalToolchain) and Zig 0.17 (brew install zig).
set -euo pipefail
cd "$(dirname "$0")/.."
ENGINE=5123a918e0fcac363bbeeb8fbb906a72eaa7a6d8   # Ghostty main (ghostty-org/ghostty)
DIR=vendor/ghostty
ZIG="${ZIG:-$(brew --prefix zig 2>/dev/null)/bin/zig}"
[ -x "$ZIG" ] || ZIG="$(command -v zig || true)"
case "$("$ZIG" version 2>/dev/null)" in 0.17.*) ;; *) echo "Zig 0.17 is required: brew install zig (or set ZIG)." >&2; exit 1 ;; esac
xcrun metal --version >/dev/null 2>&1 || { echo "The Metal toolchain is required: xcodebuild -downloadComponent MetalToolchain" >&2; exit 1; }
if [ ! -d "$DIR/.git" ]; then
  git init -q "$DIR"
  git -C "$DIR" remote add origin https://github.com/ghostty-org/ghostty.git
fi
git -C "$DIR" remote set-url origin https://github.com/ghostty-org/ghostty.git   # was the cmux fork before 0.1.5
if [ "$(git -C "$DIR" rev-parse -q --verify HEAD || true)" != "$ENGINE" ]; then
  git -C "$DIR" fetch -q --depth 1 origin "$ENGINE"
fi
git -C "$DIR" checkout -q -f "$ENGINE"   # without an earlier version of the patches
for p in patches/*.patch; do git -C "$DIR" apply "$PWD/$p"; done
cd "$DIR"
"$ZIG" build -Demit-xcframework=true -Dxcframework-target=native -Demit-macos-app=false -Doptimize=ReleaseFast -Dsentry=false
echo "$PWD/macos/GhosttyKit.xcframework"

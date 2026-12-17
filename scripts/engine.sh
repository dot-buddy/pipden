#!/bin/bash
# Gets and builds the terminal engine into vendor/ghostty. Once per Mac, or after changing ENGINE or the patch. Downloads about 1 GB of source packages.
# Needs: Xcode with the Metal toolchain (xcodebuild -downloadComponent MetalToolchain) and Zig 0.16 (brew install zig@0.16).
set -euo pipefail
cd "$(dirname "$0")/.."
ENGINE=88c3325dc9698d887da7e07ee0f9b79c53020be2   # cmux team fork of Ghostty
DIR=vendor/ghostty
ZIG="${ZIG:-$(brew --prefix zig@0.16 2>/dev/null)/bin/zig}"
[ -x "$ZIG" ] || ZIG="$(command -v zig || true)"
case "$("$ZIG" version 2>/dev/null)" in 0.16.*) ;; *) echo "Zig 0.16 is required: brew install zig@0.16 (or set ZIG)." >&2; exit 1 ;; esac
xcrun metal --version >/dev/null 2>&1 || { echo "The Metal toolchain is required: xcodebuild -downloadComponent MetalToolchain" >&2; exit 1; }
if [ ! -d "$DIR/.git" ]; then
  git init -q "$DIR"
  git -C "$DIR" remote add origin https://github.com/manaflow-ai/ghostty.git
fi
if [ "$(git -C "$DIR" rev-parse -q --verify HEAD || true)" != "$ENGINE" ]; then
  git -C "$DIR" fetch -q --depth 1 origin "$ENGINE"
fi
git -C "$DIR" checkout -q -f "$ENGINE"   # without an earlier version of the patches
for p in patches/*.patch; do git -C "$DIR" apply "$PWD/$p"; done
cd "$DIR"
"$ZIG" build -Demit-xcframework=true -Dxcframework-target=native -Demit-macos-app=false -Doptimize=ReleaseFast -Dsentry=false
echo "$PWD/macos/GhosttyKit.xcframework"

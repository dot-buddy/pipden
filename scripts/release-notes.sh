#!/bin/bash
# Prints the part of CHANGELOG.md about one version. Fails if there is none. Usage: scripts/release-notes.sh 1.2.3
set -euo pipefail
cd "$(dirname "$0")/.."
NOTES="$(awk -v v="$1" '/^## /{on = ($2 == v); next} on' CHANGELOG.md)"
[ -n "${NOTES//[[:space:]]/}" ] || { echo "CHANGELOG.md has no section \"## $1\"." >&2; exit 1; }
printf '%s\n' "$NOTES"

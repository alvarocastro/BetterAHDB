#!/bin/sh
# Symlinks this checkout, and each plugin in Plugins/, into the WoW Forever AddOns folder, so a /reload in game picks
# up edits.
# Usage: scripts/link.sh [path to the World of Warcraft folder]
set -e
WOW="${1:-/Applications/World of Warcraft}"
ADDONS="$WOW/_forever_/Interface/AddOns"
SRC="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ADDONS"

link() { # link <source folder> <addon name>
  if [ -e "$ADDONS/$2" ] && [ ! -L "$ADDONS/$2" ]; then
    echo "$ADDONS/$2 exists and is not a symlink: remove it first" >&2
    exit 1
  fi
  ln -sfn "$1" "$ADDONS/$2"
  echo "linked $ADDONS/$2 -> $1"
}

link "$SRC" BetterAHDB
for dir in "$SRC"/Plugins/*/; do
  dir="${dir%/}"
  link "$dir" "$(basename "$dir")"
done

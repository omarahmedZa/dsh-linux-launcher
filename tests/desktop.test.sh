#!/usr/bin/env bash
# Validates the desktop entry template and the shipped icons.

set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
TEMPLATE="$ROOT/desktop/dsh.desktop.in"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

EXEC="$tmp/prefix/bin/dsh-launcher"
mkdir -p "$(dirname "$EXEC")"
: >"$EXEC"
chmod +x "$EXEC"

sed -e "s|@EXEC@|$EXEC|g" -e "s|@ICON@|dsh|g" -e "s|@VERSION@|1.0|g" "$TEMPLATE" >"$tmp/dsh.desktop"

if command -v desktop-file-validate >/dev/null 2>&1; then
  desktop-file-validate "$tmp/dsh.desktop"
fi

grep -qx "Type=Application" "$tmp/dsh.desktop"
grep -qx "Name=DSH" "$tmp/dsh.desktop"
grep -qx "Exec=$EXEC" "$tmp/dsh.desktop"
grep -qx "Icon=dsh" "$tmp/dsh.desktop"
grep -qx "Terminal=false" "$tmp/dsh.desktop"
grep -qx "Categories=Development;" "$tmp/dsh.desktop"
grep -q '^Keywords=.*deepseek;.*harness;.*dsh;.*ai;.*agent;' "$tmp/dsh.desktop"
grep -qx '\[Desktop Action Stop\]' "$tmp/dsh.desktop"

action_exec=$(awk '/^\[Desktop Action Stop\]/{found=1} found && /^Exec=/{sub(/^Exec=/, ""); print; exit}' "$tmp/dsh.desktop")
[ "$action_exec" = "$EXEC --stop" ]

if grep -q '@[A-Z_]*@' "$tmp/dsh.desktop"; then
  echo "unrendered template token remains" >&2
  exit 1
fi

file "$ROOT/icons/dsh-512.png" | grep -q '512 x 512'
file "$ROOT/icons/dsh-512.png" | grep -q 'RGBA'
[ -s "$ROOT/icons/dsh.svg" ]

echo "desktop entry and icons OK"

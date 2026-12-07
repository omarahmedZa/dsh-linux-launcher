#!/usr/bin/env bash
# Install the DSH launcher for the current user. No sudo required.
#
# Installs:
#   $PREFIX/bin/dsh-launcher
#   $PREFIX/share/applications/dsh.desktop
#   $PREFIX/share/icons/hicolor/{scalable,512x512}/apps/dsh.*
#
# Run from a checkout of the repository.

set -euo pipefail

APP_NAME="DSH"
VERSION="1.0"
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

PREFIX="${HOME}/.local"
DO_UNINSTALL=0
INSTALL_DSH=0
KEEP_LEGACY=0

usage() {
  cat <<'EOF'
Usage: install.sh [options]

Install the DSH launcher for the current user. No sudo required.

Options:
  --prefix DIR    Install under DIR (default: ~/.local)
  --install-dsh   Run `npm install -g @deepseek-ai/dsh` after installing
  --keep-legacy   Keep the old deepseek-harness launcher and menu entry
  --uninstall     Remove files installed by this script
  --help, -h      Show this help and exit
EOF
}

die() {
  printf 'install.sh: %s\n' "$*" >&2
  exit 1
}

warn() {
  printf 'install.sh: %s\n' "$*" >&2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix)
      [ $# -ge 2 ] || {
        usage >&2
        exit 2
      }
      PREFIX=$2
      shift 2
      ;;
    --install-dsh)
      INSTALL_DSH=1
      shift
      ;;
    --keep-legacy)
      KEEP_LEGACY=1
      shift
      ;;
    --uninstall)
      DO_UNINSTALL=1
      shift
      ;;
    --help | -h)
      usage
      exit 0
      ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
done

if [ "$(id -u)" -eq 0 ]; then
  die "Do not run this installer as root."
fi

case "$PREFIX" in
  /*) ;;
  *)
    usage >&2
    exit 2
    ;;
esac

PREFIX=${PREFIX%/}
[ -n "$PREFIX" ] || die "Invalid prefix: /"

BIN_DIR="$PREFIX/bin"
APP_DIR="$PREFIX/share/applications"
ICON_SCALABLE_DIR="$PREFIX/share/icons/hicolor/scalable/apps"
ICON_512_DIR="$PREFIX/share/icons/hicolor/512x512/apps"

LAUNCHER="$BIN_DIR/dsh-launcher"
DESKTOP_FILE="$APP_DIR/dsh.desktop"
ICON_SVG="$ICON_SCALABLE_DIR/dsh.svg"
ICON_PNG="$ICON_512_DIR/dsh.png"

data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
case "$data_home" in
  /*) ;;
  *) data_home="$HOME/.local/share" ;;
esac

refresh_caches() {
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$APP_DIR" >/dev/null 2>&1 || true
  fi
  if command -v gtk-update-icon-cache >/dev/null 2>&1 \
    && [ -f "$PREFIX/share/icons/hicolor/index.theme" ]; then
    gtk-update-icon-cache -f -t "$PREFIX/share/icons/hicolor" >/dev/null 2>&1 || true
  fi
}

uninstall() {
  if [ -x "$LAUNCHER" ]; then
    "$LAUNCHER" --stop >/dev/null 2>&1 || true
  fi
  rm -f -- "$LAUNCHER" "$DESKTOP_FILE" "$ICON_SVG" "$ICON_PNG"
  refresh_caches
  printf 'Removed DSH from %s.\n' "$PREFIX"
  printf 'Your ~/.dsh data was left untouched.\n'
}

require_source() {
  [ -f "$1" ] || die "Missing source file: $1 (run install.sh from a full checkout)"
}

render_desktop_file() {
  local escaped_exec
  escaped_exec=$(printf '%s' "$LAUNCHER" | sed 's/[&|]/\\&/g')
  sed \
    -e "s|@EXEC@|$escaped_exec|g" \
    -e "s|@ICON@|dsh|g" \
    -e "s|@VERSION@|$VERSION|g" \
    "$SCRIPT_DIR/desktop/dsh.desktop.in" >"$DESKTOP_FILE"
  chmod 644 "$DESKTOP_FILE"
}

install_files() {
  require_source "$SCRIPT_DIR/bin/dsh-launcher"
  require_source "$SCRIPT_DIR/desktop/dsh.desktop.in"
  require_source "$SCRIPT_DIR/icons/dsh.svg"
  require_source "$SCRIPT_DIR/icons/dsh-512.png"

  mkdir -p -- "$BIN_DIR" "$APP_DIR" "$ICON_SCALABLE_DIR" "$ICON_512_DIR"
  install -m 755 -- "$SCRIPT_DIR/bin/dsh-launcher" "$LAUNCHER"
  install -m 644 -- "$SCRIPT_DIR/icons/dsh.svg" "$ICON_SVG"
  install -m 644 -- "$SCRIPT_DIR/icons/dsh-512.png" "$ICON_PNG"
  render_desktop_file
}

remove_legacy() {
  [ "$KEEP_LEGACY" -eq 0 ] || return 0
  # The legacy files live in the user's menu paths, so only replace them when
  # installing there. A custom --prefix must not touch the real menu.
  [ "$PREFIX" = "$HOME/.local" ] || return 0
  local stamp n path backup
  stamp=$(date +%Y%m%d%H%M%S)
  for path in \
    "$HOME/.local/bin/deepseek-harness" \
    "$data_home/applications/deepseek-harness.desktop"; do
    if [ -e "$path" ] || [ -L "$path" ]; then
      backup="$path.bak-$stamp"
      n=1
      while [ -e "$backup" ]; do
        backup="$path.bak-$stamp-$n"
        n=$((n + 1))
      done
      mv -- "$path" "$backup"
      printf 'Backed up legacy file: %s\n' "$backup"
    fi
  done
}

if [ "$DO_UNINSTALL" -eq 1 ]; then
  uninstall
  exit 0
fi

install_files
remove_legacy
refresh_caches

if ! command -v dsh >/dev/null 2>&1; then
  warn "dsh was not found on PATH. Install it with: npm install -g @deepseek-ai/dsh"
  warn "The launcher also checks nvm's node bins at startup."
fi

if [ "$INSTALL_DSH" -eq 1 ]; then
  if ! command -v npm >/dev/null 2>&1; then
    die "npm was not found. Install Node.js first."
  fi
  printf 'Installing @deepseek-ai/dsh...\n'
  npm install -g @deepseek-ai/dsh || die "npm install failed."
fi

printf 'Installed %s to %s\n' "$APP_NAME" "$PREFIX"
printf 'Search for "DSH" in your apps menu, or run: %s\n' "$LAUNCHER"

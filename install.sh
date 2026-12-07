#!/usr/bin/env bash
# Install the DSH launcher for the current user. Runs unprivileged by
# default; system-wide dependency mode uses sudo.
#
# Run from a checkout of the repository.

set -euo pipefail

APP_NAME="DSH"
VERSION="1.0"

SRC=${BASH_SOURCE[0]:-$0}
if [ ! -f "$SRC" ]; then
  printf 'install.sh: run this script from a full checkout, for example: ./install.sh\n' >&2
  exit 1
fi
SCRIPT_DIR=$(cd -- "$(dirname -- "$SRC")" && pwd)

PREFIX="${HOME}/.local"
DO_UNINSTALL=0
INSTALL_DSH=0
KEEP_LEGACY=0
DEPS_MODE=""
ASSUME_YES=0
NPM_BIN=""
NODE_JUST_INSTALLED=0
NODE_VERSION="26.13.1"
DSH_NODE_BASE="${DSH_NODE_BASE:-/usr/local}"
NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
export NVM_DIR

usage() {
  cat <<'EOF'
Usage: install.sh [options]

Install the DSH launcher for the current user.

Options:
  --prefix DIR    Install under DIR (default: ~/.local)
  --install-dsh   Run `npm install -g @deepseek-ai/dsh` after installing
  --keep-legacy   Keep the old deepseek-harness launcher, entry, and icons
  --deps MODE     Install missing requirements: user, system, or none
  --no-deps       Alias for --deps=none
  --yes, -y       Run sudo apt-get without asking (sudo may still prompt)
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
    --deps)
      [ $# -ge 2 ] || {
        usage >&2
        exit 2
      }
      DEPS_MODE=$2
      shift 2
      ;;
    --deps=*)
      DEPS_MODE=${1#--deps=}
      [ -n "$DEPS_MODE" ] || {
        usage >&2
        exit 2
      }
      shift
      ;;
    --no-deps)
      DEPS_MODE=none
      shift
      ;;
    --yes | -y)
      ASSUME_YES=1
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

case "$DEPS_MODE" in
  "" | user | system | none) ;;
  *)
    printf 'install.sh: invalid --deps mode: %s (expected user, system, or none)\n' "$DEPS_MODE" >&2
    usage >&2
    exit 2
    ;;
esac

data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
case "$data_home" in
  /*) ;;
  *) data_home="$HOME/.local/share" ;;
esac

# The default prefix installs into the user's XDG data directory so a custom
# XDG_DATA_HOME still shows the menu entry. Custom prefixes stay self-contained.
if [ "$PREFIX" = "$HOME/.local" ]; then
  SHARE_DIR="$data_home"
else
  SHARE_DIR="$PREFIX/share"
fi

BIN_DIR="$PREFIX/bin"
APP_DIR="$SHARE_DIR/applications"
ICON_SCALABLE_DIR="$SHARE_DIR/icons/hicolor/scalable/apps"
ICON_512_DIR="$SHARE_DIR/icons/hicolor/512x512/apps"

LAUNCHER="$BIN_DIR/dsh-launcher"
DESKTOP_FILE="$APP_DIR/dsh.desktop"
ICON_SVG="$ICON_SCALABLE_DIR/dsh.svg"
ICON_PNG="$ICON_512_DIR/dsh.png"

refresh_caches() {
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$APP_DIR" >/dev/null 2>&1 || true
  fi
  if command -v gtk-update-icon-cache >/dev/null 2>&1 \
    && [ -d "$SHARE_DIR/icons/hicolor" ]; then
    gtk-update-icon-cache -f -t "$SHARE_DIR/icons/hicolor" >/dev/null 2>&1 || true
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

version_ge() {
  [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" = "$2" ]
}

version_supported() {
  local version=${1#v} major
  major=${version%%.*}
  case "$major" in
    24) version_ge "$version" "24.22.3" ;;
    2[6-9] | [3-9][0-9]) version_ge "$version" "26.13.1" ;;
    *) return 1 ;;
  esac
}

node_bin_supported() {
  local bin=$1 raw
  [ -x "$bin" ] || return 1
  raw=$("$bin" --version 2>/dev/null) || return 1
  version_supported "$raw"
}

node_supported_any() {
  local candidate nvm_dir="${NVM_DIR:-$HOME/.nvm}"
  if command -v node >/dev/null 2>&1 && node_bin_supported "$(command -v node)"; then
    return 0
  fi
  if [ -x "$DSH_NODE_BASE/bin/node" ] && node_bin_supported "$DSH_NODE_BASE/bin/node"; then
    return 0
  fi
  if [ "$DSH_NODE_BASE" = "/usr/local" ] &&
    [ -x /usr/local/bin/node ] &&
    node_bin_supported /usr/local/bin/node; then
    return 0
  fi
  for candidate in "$nvm_dir"/versions/node/*/bin/node; do
    [ -x "$candidate" ] || continue
    node_bin_supported "$candidate" && return 0
  done
  return 1
}

dsh_available() {
  local candidate nvm_dir="${NVM_DIR:-$HOME/.nvm}"
  if command -v dsh >/dev/null 2>&1; then
    return 0
  fi
  for candidate in \
    "$DSH_NODE_BASE/bin/dsh" \
    "$nvm_dir"/versions/node/*/bin/dsh; do
    [ -x "$candidate" ] && return 0
  done
  return 1
}

browser_available() {
  local browser
  if [ -n "${BROWSER:-}" ]; then
    return 0
  fi
  command -v xdg-open >/dev/null 2>&1 || return 1
  for browser in firefox google-chrome chromium chromium-browser brave-browser microsoft-edge; do
    command -v "$browser" >/dev/null 2>&1 && return 0
  done
  return 1
}

compute_missing() {
  MISSING=()
  command -v curl >/dev/null 2>&1 || MISSING+=("curl")
  if ! command -v flock >/dev/null 2>&1 || ! command -v setsid >/dev/null 2>&1; then
    MISSING+=("util-linux")
  fi
  command -v xdg-open >/dev/null 2>&1 || MISSING+=("xdg-utils")
  command -v notify-send >/dev/null 2>&1 || MISSING+=("notify-send")
  command -v git >/dev/null 2>&1 || MISSING+=("git")
  command -v xz >/dev/null 2>&1 || MISSING+=("xz")
  node_supported_any || MISSING+=("Node 24.22.3+")
  dsh_available || MISSING+=("dsh")
}

select_deps_mode() {
  [ -z "$DEPS_MODE" ] || return 0
  compute_missing
  if [ ${#MISSING[@]} -eq 0 ]; then
    DEPS_MODE=none
    return 0
  fi

  local list answer
  list=$(printf '%s, ' "${MISSING[@]}")
  list=${list%, }

  if [ -t 0 ] && [ -t 1 ]; then
    printf 'Missing requirements: %s\n' "$list"
    printf '  1) User-local (recommended): Node via nvm, dsh via npm\n'
    printf '  2) System-wide: Node in /usr/local, dsh via sudo\n'
    printf '  3) Skip dependency installation\n'
    printf 'Choice [1]: '
    read -r answer || answer=1
    case "${answer:-1}" in
      1) DEPS_MODE=user ;;
      2) DEPS_MODE=system ;;
      3) DEPS_MODE=none ;;
      *)
        warn "Unrecognized choice; using user-local mode."
        DEPS_MODE=user
        ;;
    esac
  else
    DEPS_MODE=user
    printf 'Missing requirements: %s; using user-local mode (pass --deps=system for system-wide).\n' "$list"
  fi
}

find_supported_nvm_node() {
  local candidate best=""
  for candidate in "$NVM_DIR"/versions/node/*/bin/node; do
    [ -x "$candidate" ] || continue
    node_bin_supported "$candidate" || continue
    if [ -z "$best" ] ||
      [ "$(printf '%s\n%s\n' "$best" "$candidate" | sort -V | tail -n 1)" = "$candidate" ]; then
      best=$candidate
    fi
  done
  [ -n "$best" ] || return 1
  printf '%s\n' "$best"
}

install_nvm_if_needed() {
  [ -s "$NVM_DIR/nvm.sh" ] && return 0
  if ! command -v git >/dev/null 2>&1; then
    warn "git is required to install nvm."
    return 1
  fi
  local tmp="${NVM_DIR}.tmp.$$" log="${NVM_DIR}.clone.log" tag
  rm -rf "$tmp"
  printf 'Installing nvm into %s...\n' "$NVM_DIR"
  if ! git clone --depth 1 https://github.com/nvm-sh/nvm.git "$tmp" >"$log" 2>&1; then
    warn "git clone failed; see $log"
    rm -rf "$tmp"
    return 1
  fi
  if (cd "$tmp" && git fetch --tags --depth 1 >/dev/null 2>&1); then
    tag=$(git -C "$tmp" describe --tags --abbrev=0 2>/dev/null || true)
    if [ -n "$tag" ]; then
      git -C "$tmp" checkout -q "$tag" >/dev/null 2>&1 || true
    fi
  fi
  if [ -e "$NVM_DIR" ] && [ ! -s "$NVM_DIR/nvm.sh" ]; then
    mv "$NVM_DIR" "$NVM_DIR.broken-$(date +%Y%m%d%H%M%S)" || {
      rm -rf "$tmp"
      return 1
    }
  fi
  rmdir "$NVM_DIR" 2>/dev/null || true
  if ! mv "$tmp" "$NVM_DIR"; then
    rm -rf "$tmp"
    return 1
  fi
  rm -f "$log"
}

bootstrap_user_node() {
  local node_bin nvm_node node_path npm_path prefix
  if command -v node >/dev/null 2>&1 &&
    node_bin_supported "$(command -v node)" &&
    command -v npm >/dev/null 2>&1; then
    node_path=$(readlink -f "$(command -v node)")
    case "$node_path" in
      "$NVM_DIR"/*)
        NPM_BIN=$(command -v npm)
        return 0
        ;;
    esac
    npm_path=$(command -v npm)
    prefix=$("$npm_path" prefix -g 2>/dev/null || true)
    if [ -n "$prefix" ] && { [ -w "$prefix/lib/node_modules" ] || [ -w "$prefix" ]; }; then
      NPM_BIN=$npm_path
      return 0
    fi
  fi

  nvm_node=$(find_supported_nvm_node || true)
  if [ -z "$nvm_node" ]; then
    install_nvm_if_needed || die "Could not install nvm."
    # shellcheck source=/dev/null
    . "$NVM_DIR/nvm.sh" || die "Could not load nvm from $NVM_DIR/nvm.sh"
    printf 'Installing Node 26.13.1 with nvm...\n'
    nvm install 26.13.1 || die "nvm install 26.13.1 failed."
    NODE_JUST_INSTALLED=1
    nvm_node=$(find_supported_nvm_node || true)
    [ -n "$nvm_node" ] || die "nvm finished but no supported Node was found."
  fi

  node_bin=$(dirname "$nvm_node")
  export PATH="$node_bin:$PATH"
  NPM_BIN="$node_bin/npm"
  [ -x "$NPM_BIN" ] || die "npm was not found next to $nvm_node."
}

install_dsh() {
  [ -n "$NPM_BIN" ] || NPM_BIN=$(command -v npm 2>/dev/null || true)
  [ -n "$NPM_BIN" ] || die "npm was not found. Install Node.js first."
  if [ "$DEPS_MODE" = system ]; then
    sudo env "PATH=$(dirname "$NPM_BIN"):$PATH" "$NPM_BIN" install -g @deepseek-ai/dsh ||
      die "npm install failed."
  else
    "$NPM_BIN" install -g @deepseek-ai/dsh || die "npm install failed."
  fi
}

maybe_install_dsh() {
  if [ "$INSTALL_DSH" -eq 1 ] ||
    [ "$NODE_JUST_INSTALLED" -eq 1 ] ||
    ! dsh_available; then
    install_dsh
  fi
}

install_system_packages() {
  local -a packages=()
  local -a cmd=()
  local answer

  command -v curl >/dev/null 2>&1 || packages+=("curl")
  if ! command -v flock >/dev/null 2>&1 || ! command -v setsid >/dev/null 2>&1; then
    packages+=("util-linux")
  fi
  command -v xdg-open >/dev/null 2>&1 || packages+=("xdg-utils")
  command -v notify-send >/dev/null 2>&1 || packages+=("libnotify-bin")
  command -v git >/dev/null 2>&1 || packages+=("git")
  command -v xz >/dev/null 2>&1 || packages+=("xz-utils")

  [ ${#packages[@]} -gt 0 ] || return 0
  if ! command -v apt-get >/dev/null 2>&1; then
    warn "Install these packages with your package manager: ${packages[*]}"
    return 0
  fi
  if ! command -v sudo >/dev/null 2>&1; then
    warn "sudo was not found. Install these packages as an administrator: ${packages[*]}"
    return 0
  fi

  cmd=(sudo apt-get install -y "${packages[@]}")
  if [ "$ASSUME_YES" -eq 1 ]; then
    printf 'Installing system packages: %s\n' "${packages[*]}"
    "${cmd[@]}" || {
      warn "System package installation failed."
      warn "Run: ${cmd[*]}"
    }
  elif [ -t 0 ] && [ -t 1 ]; then
    printf 'Install missing system packages (%s)? [y/N] ' "${packages[*]}"
    read -r answer || answer=""
    case "$answer" in
      y | Y | yes | YES)
        "${cmd[@]}" || {
          warn "System package installation failed."
          warn "Run: ${cmd[*]}"
        }
        ;;
      *)
        printf 'Skipped. Run: %s\n' "${cmd[*]}"
        ;;
    esac
  else
    printf 'Missing system packages: %s\n' "${packages[*]}"
    printf 'Run: %s\n' "${cmd[*]}"
  fi
}

node_tarball_arch() {
  case "$(uname -m)" in
    x86_64 | amd64) printf 'x64\n' ;;
    aarch64 | arm64) printf 'arm64\n' ;;
    armv7l) printf 'armv7l\n' ;;
    ppc64le) printf 'ppc64le\n' ;;
    s390x) printf 's390x\n' ;;
    *) return 1 ;;
  esac
}

bootstrap_system_node() {
  local arch url tmp dest bin
  local base="$DSH_NODE_BASE"
  if [ -x "$base/bin/node" ] && node_bin_supported "$base/bin/node"; then
    NPM_BIN="$base/bin/npm"
    export PATH="$base/bin:$PATH"
    return 0
  fi

  arch=$(node_tarball_arch) || die "Unsupported architecture: $(uname -m)"
  url="https://nodejs.org/dist/v$NODE_VERSION/node-v$NODE_VERSION-linux-$arch.tar.xz"
  tmp=$(mktemp -d)

  printf 'Installing Node %s into %s...\n' "$NODE_VERSION" "$base"
  if ! curl -fsSL "$url" -o "$tmp/node.tar.xz"; then
    rm -rf "$tmp"
    die "Could not download $url"
  fi
  if ! curl -fsSL "https://nodejs.org/dist/v$NODE_VERSION/SHASUMS256.txt" -o "$tmp/SHASUMS256.txt"; then
    rm -rf "$tmp"
    die "Could not download the Node checksum file."
  fi
  local expected actual
  expected=$(grep " node-v$NODE_VERSION-linux-$arch.tar.xz\$" "$tmp/SHASUMS256.txt" | awk '{print $1}')
  actual=$(sha256sum "$tmp/node.tar.xz" | awk '{print $1}')
  if [ -z "$expected" ] || [ "$expected" != "$actual" ]; then
    rm -rf "$tmp"
    die "Node tarball checksum verification failed."
  fi
  if ! sudo mkdir -p "$base/lib/nodejs" "$base/bin"; then
    rm -rf "$tmp"
    die "Could not create $base/lib/nodejs"
  fi
  if ! sudo tar -xJf "$tmp/node.tar.xz" -C "$base/lib/nodejs"; then
    rm -rf "$tmp"
    die "Could not extract Node."
  fi

  dest="$base/lib/nodejs/node-v$NODE_VERSION-linux-$arch"
  for bin in node npm npx corepack; do
    if [ -e "$dest/bin/$bin" ]; then
      sudo ln -sfn "$dest/bin/$bin" "$base/bin/$bin" || {
        rm -rf "$tmp"
        die "Could not link $bin into $base/bin"
      }
    fi
  done
  rm -rf "$tmp"

  node_bin_supported "$base/bin/node" || die "The installed Node could not be verified."
  NODE_JUST_INSTALLED=1
  NPM_BIN="$base/bin/npm"
  export PATH="$base/bin:$PATH"
}

quote_exec() {
  # shellcheck disable=SC2016 # the backtick is a literal sed expression
  printf '%s' "$1" | sed \
    -e 's/\\/\\\\/g' \
    -e 's/"/\\"/g' \
    -e 's/`/\\`/g' \
    -e 's/\$/\\$/g' \
    -e 's/%/%%/g'
}

render_desktop_file() {
  local quoted escaped_exec
  quoted="\"$(quote_exec "$LAUNCHER")\""
  escaped_exec=$(printf '%s' "$quoted" | sed 's/[\\&|]/\\&/g')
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
    "$BIN_DIR/deepseek-harness" \
    "$APP_DIR/deepseek-harness.desktop" \
    "$ICON_SCALABLE_DIR/deepseek-harness.svg" \
    "$ICON_512_DIR/deepseek-harness.png"; do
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

select_deps_mode

if [ "$DEPS_MODE" = user ]; then
  install_system_packages
  bootstrap_user_node
  maybe_install_dsh
elif [ "$DEPS_MODE" = system ]; then
  install_system_packages
  bootstrap_system_node
  maybe_install_dsh
fi

install_files
remove_legacy
refresh_caches

if [ "$INSTALL_DSH" -eq 1 ] && [ "$DEPS_MODE" = none ]; then
  if ! command -v npm >/dev/null 2>&1; then
    die "npm was not found. Install Node.js first."
  fi
  printf 'Installing @deepseek-ai/dsh...\n'
  npm install -g @deepseek-ai/dsh || die "npm install failed."
fi

if [ "$DEPS_MODE" = none ]; then
  compute_missing
  if [ ${#MISSING[@]} -gt 0 ]; then
    missing_list=$(printf '%s, ' "${MISSING[@]}")
    missing_list=${missing_list%, }
    printf 'Missing requirements: %s\n' "$missing_list"
    if ! dsh_available; then
      printf 'Install dsh with: npm install -g @deepseek-ai/dsh\n'
    fi
    printf 'Re-run without --deps=none to install them.\n'
  fi
else
  if ! node_supported_any; then
    warn "Node.js satisfying DSH was not found after installation."
    warn "Install Node 24.22.3+ in the 24.x series, or 26.13.1+."
  fi
  if ! dsh_available; then
    warn "dsh was not found after installation."
    warn "Install it with: npm install -g @deepseek-ai/dsh"
  fi
fi

if ! browser_available; then
  warn "No browser found. The launcher will print the URL instead."
  warn "Install one, for example: sudo apt-get install firefox"
fi

printf 'Installed %s to %s\n' "$APP_NAME" "$PREFIX"
printf 'Search for "DSH" in your apps menu, or run: %s\n' "$LAUNCHER"

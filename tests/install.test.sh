#!/usr/bin/env bash
# Tests install.sh against throwaway HOME/prefix directories.

set -uo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
INSTALLER="$ROOT/install.sh"

pass=0
fail=0
case_dir=""
PREFIX=""

new_env() {
  case_dir=$(mktemp -d)
  export HOME="$case_dir/home"
  export XDG_DATA_HOME="$HOME/.local/share"
  PREFIX="$case_dir/prefix"
  export PREFIX
  export NPM_LOG="$case_dir/npm.log"
  export NVM_DIR="$HOME/.nvm"
  export DSH_NODE_BASE="$case_dir/system-node"
  unset BROWSER
  : >"$NPM_LOG"
  mkdir -p "$HOME" "$case_dir/bin" "$PREFIX"
  export PATH="$case_dir/bin:/usr/bin:/bin"
}

cleanup_case() {
  rm -rf "$case_dir"
}

run_case() {
  local name=$1
  shift
  local status
  (set -Eeuo pipefail; new_env; trap cleanup_case EXIT; "$@")
  status=$?
  if [ "$status" -eq 0 ]; then
    printf 'PASS %s\n' "$name"
    pass=$((pass + 1))
  else
    printf 'FAIL %s\n' "$name"
    fail=$((fail + 1))
  fi
}

share_dir() {
  if [ "$PREFIX" = "$HOME/.local" ]; then
    printf '%s\n' "${XDG_DATA_HOME:-$HOME/.local/share}"
  else
    printf '%s\n' "$PREFIX/share"
  fi
}

# Minimal PATH with stubs for system mode. Callers save/restore PATH.
make_minbin() {
  local minbin="$case_dir/minbin" cmd path
  mkdir -p "$minbin"
  for cmd in bash id sed install date mv rm chmod mkdir dirname sort head tail mktemp cat ln touch env sha256sum grep awk tr; do
    path=$(command -v "$cmd" 2>/dev/null) || continue
    ln -s "$path" "$minbin/$cmd"
  done

  export SUDO_LOG="$case_dir/sudo.log"
  export APT_LOG="$case_dir/apt.log"
  export CURL_LOG="$case_dir/curl.log"
  export TAR_LOG="$case_dir/tar.log"
  : >"$SUDO_LOG"
  : >"$APT_LOG"
  : >"$CURL_LOG"
  : >"$TAR_LOG"

  cat >"$minbin/uname" <<EOF
#!/usr/bin/env bash
echo ${MOCK_UNAME:-x86_64}
EOF
  cat >"$minbin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SUDO_LOG"
"$@"
EOF
  cat >"$minbin/apt-get" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$APT_LOG"
EOF
  cat >"$minbin/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$CURL_LOG"
out=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o)
      out=$2
      shift 2
      ;;
    *) shift ;;
  esac
done
[ -n "$out" ] || exit 0
case "$out" in
  */SHASUMS256.txt)
    hash=$(printf '' | sha256sum | awk '{print $1}')
    {
      printf '%s  node-v26.13.1-linux-x64.tar.xz\n' "$hash"
      printf '%s  node-v26.13.1-linux-arm64.tar.xz\n' "$hash"
    } >"$out"
    ;;
  *) : >"$out" ;;
esac
EOF
  cat >"$minbin/tar" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$TAR_LOG"
dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C)
      dir=$2
      shift 2
      ;;
    *) shift ;;
  esac
done
[ -n "$dir" ] || exit 0
bindir="$dir/node-v26.13.1-linux-${MOCK_ARCH:-x64}/bin"
mkdir -p "$bindir"
printf '#!/usr/bin/env bash\necho v26.13.1\n' >"$bindir/node"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"$NPM_LOG"\n' >"$bindir/npm"
chmod +x "$bindir/node" "$bindir/npm"
EOF
  chmod +x "$minbin/uname" "$minbin/sudo" "$minbin/apt-get" "$minbin/curl" "$minbin/tar"
}

install_app() {
  bash "$INSTALLER" --prefix "$PREFIX" --no-deps "$@"
}

assert_files() {
  local share
  share=$(share_dir)
  [ -x "$PREFIX/bin/dsh-launcher" ]
  [ -f "$share/applications/dsh.desktop" ]
  [ -f "$share/icons/hicolor/scalable/apps/dsh.svg" ]
  [ -f "$share/icons/hicolor/512x512/apps/dsh.png" ]
  [ "$(stat -c '%a' "$share/applications/dsh.desktop")" = "644" ]
}

t_help() {
  bash "$INSTALLER" --help | grep -q "Usage: install.sh"
}

t_install_files() {
  local share
  share=$(share_dir)
  install_app
  assert_files
  grep -qx "Exec=\"$PREFIX/bin/dsh-launcher\"" "$share/applications/dsh.desktop"
  grep -qx "Icon=dsh" "$share/applications/dsh.desktop"
}

t_idempotent() {
  install_app
  install_app
  assert_files
}

t_missing_dsh_hint() {
  local out
  out=$(install_app 2>&1)
  assert_files
  grep -q "npm install -g @deepseek-ai/dsh" <<<"$out"
}

t_relative_prefix() {
  local status
  set +e
  bash "$INSTALLER" --prefix relative/dir >/dev/null 2>&1
  status=$?
  set -e
  [ "$status" -eq 2 ]
}

t_unknown_flag() {
  local status
  set +e
  bash "$INSTALLER" --wat >/dev/null 2>&1
  status=$?
  set -e
  [ "$status" -eq 2 ]
}

t_refuses_root() {
  local status
  mkdir -p "$case_dir/rootbin"
  cat >"$case_dir/rootbin/id" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "-u" ]; then
  echo 0
  exit 0
fi
exec /usr/bin/id "$@"
EOF
  chmod +x "$case_dir/rootbin/id"
  set +e
  PATH="$case_dir/rootbin:/usr/bin:/bin" bash "$INSTALLER" --prefix "$PREFIX" >/dev/null 2>&1
  status=$?
  set -e
  [ "$status" -eq 1 ]
}

t_update_desktop_exec() {
  local share
  share=$(share_dir)
  install_app
  grep -qx "Exec=\"$PREFIX/bin/dsh-launcher\"" "$share/applications/dsh.desktop"
  grep -qx "Exec=\"$PREFIX/bin/dsh-launcher\" --stop" "$share/applications/dsh.desktop"
}

t_uninstall_owned_only() {
  install_app
  mkdir -p "$PREFIX/bin" "$HOME/.dsh/sessions"
  : >"$PREFIX/bin/unrelated-tool"
  : >"$HOME/.dsh/sessions/keep-me"
  bash "$INSTALLER" --prefix "$PREFIX" --uninstall
  [ ! -e "$PREFIX/bin/dsh-launcher" ]
  [ ! -e "$(share_dir)/applications/dsh.desktop" ]
  [ ! -e "$(share_dir)/icons/hicolor/scalable/apps/dsh.svg" ]
  [ ! -e "$(share_dir)/icons/hicolor/512x512/apps/dsh.png" ]
  [ -e "$PREFIX/bin/unrelated-tool" ]
  [ -e "$HOME/.dsh/sessions/keep-me" ]
}

t_uninstall_preserves_dsh_home() {
  mkdir -p "$HOME/.dsh"
  : >"$HOME/.dsh/credentials.yaml"
  install_app
  bash "$INSTALLER" --prefix "$PREFIX" --uninstall
  [ -e "$HOME/.dsh/credentials.yaml" ]
}

t_legacy_replaced() {
  PREFIX="$HOME/.local"
  export PREFIX
  local share
  share=$(share_dir)
  mkdir -p "$HOME/.local/bin" "$share/applications"
  : >"$HOME/.local/bin/deepseek-harness"
  : >"$share/applications/deepseek-harness.desktop"
  install_app
  [ ! -e "$HOME/.local/bin/deepseek-harness" ]
  [ ! -e "$share/applications/deepseek-harness.desktop" ]
  ls "$HOME/.local/bin"/deepseek-harness.bak-* >/dev/null
  ls "$share/applications"/deepseek-harness.desktop.bak-* >/dev/null
  [ -f "$share/applications/dsh.desktop" ]
}

t_keep_legacy() {
  PREFIX="$HOME/.local"
  export PREFIX
  local share
  share=$(share_dir)
  mkdir -p "$HOME/.local/bin" "$share/applications"
  : >"$HOME/.local/bin/deepseek-harness"
  : >"$share/applications/deepseek-harness.desktop"
  install_app --keep-legacy
  [ -e "$HOME/.local/bin/deepseek-harness" ]
  [ -e "$share/applications/deepseek-harness.desktop" ]
}

t_custom_prefix_keeps_legacy() {
  mkdir -p "$HOME/.local/bin" "$XDG_DATA_HOME/applications"
  : >"$HOME/.local/bin/deepseek-harness"
  : >"$XDG_DATA_HOME/applications/deepseek-harness.desktop"
  install_app
  [ -e "$HOME/.local/bin/deepseek-harness" ]
  [ -e "$XDG_DATA_HOME/applications/deepseek-harness.desktop" ]
  [ -f "$PREFIX/share/applications/dsh.desktop" ]
  if ls "$HOME/.local/bin"/deepseek-harness.bak-* >/dev/null 2>&1; then
    return 1
  fi
}

t_legacy_icons_removed() {
  PREFIX="$HOME/.local"
  export PREFIX
  local share
  share=$(share_dir)
  mkdir -p "$share/icons/hicolor/scalable/apps" "$share/icons/hicolor/512x512/apps"
  : >"$share/icons/hicolor/scalable/apps/deepseek-harness.svg"
  : >"$share/icons/hicolor/512x512/apps/deepseek-harness.png"
  install_app
  [ ! -e "$share/icons/hicolor/scalable/apps/deepseek-harness.svg" ]
  [ ! -e "$share/icons/hicolor/512x512/apps/deepseek-harness.png" ]
  ls "$share/icons/hicolor/scalable/apps"/deepseek-harness.svg.bak-* >/dev/null
  ls "$share/icons/hicolor/512x512/apps"/deepseek-harness.png.bak-* >/dev/null
}

t_xdg_data_home() {
  export XDG_DATA_HOME="$HOME/data"
  PREFIX="$HOME/.local"
  export PREFIX
  mkdir -p "$XDG_DATA_HOME/applications" "$HOME/.local/bin"
  : >"$XDG_DATA_HOME/applications/deepseek-harness.desktop"
  : >"$HOME/.local/bin/deepseek-harness"
  install_app
  [ -f "$XDG_DATA_HOME/applications/dsh.desktop" ]
  [ -f "$XDG_DATA_HOME/icons/hicolor/scalable/apps/dsh.svg" ]
  [ -f "$XDG_DATA_HOME/icons/hicolor/512x512/apps/dsh.png" ]
  [ ! -e "$HOME/.local/share/applications/dsh.desktop" ]
  [ ! -e "$XDG_DATA_HOME/applications/deepseek-harness.desktop" ]
  grep -qx "Exec=\"$HOME/.local/bin/dsh-launcher\"" "$XDG_DATA_HOME/applications/dsh.desktop"
  bash "$INSTALLER" --prefix "$PREFIX" --uninstall
  [ ! -e "$XDG_DATA_HOME/applications/dsh.desktop" ]
}

t_spaced_prefix() {
  PREFIX="$case_dir/my prefix"
  export PREFIX
  install_app
  grep -qx "Exec=\"$PREFIX/bin/dsh-launcher\"" "$PREFIX/share/applications/dsh.desktop"
  grep -qx "Exec=\"$PREFIX/bin/dsh-launcher\" --stop" "$PREFIX/share/applications/dsh.desktop"
}

t_icon_cache_refresh() {
  local log="$case_dir/icon-cache.log"
  cat >"$case_dir/bin/gtk-update-icon-cache" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$ICON_CACHE_LOG"
EOF
  chmod +x "$case_dir/bin/gtk-update-icon-cache"
  export ICON_CACHE_LOG="$log"
  install_app
  grep -q -- "-f -t" "$log"
  grep -q "icons/hicolor" "$log"
}

t_node_old_warns() {
  local out
  cat >"$case_dir/bin/node" <<'EOF'
#!/usr/bin/env bash
echo v20.0.0
EOF
  chmod +x "$case_dir/bin/node"
  out=$(install_app 2>&1)
  grep -q "Node 24.22.3" <<<"$out"
}

t_node_ok_no_warning() {
  local out
  cat >"$case_dir/bin/node" <<'EOF'
#!/usr/bin/env bash
echo v26.13.1
EOF
  chmod +x "$case_dir/bin/node"
  out=$(install_app 2>&1)
  if grep -q "Node 24.22.3" <<<"$out"; then
    return 1
  fi
}

t_piped_install_fails() {
  local out status
  set +e
  out=$(bash <"$INSTALLER" 2>&1)
  status=$?
  set -e
  [ "$status" -eq 1 ]
  grep -q "full checkout" <<<"$out"
}

t_no_deps_skips_network() {
  local marker="$case_dir/network-called"
  for cmd in git curl sudo npm; do
    cat >"$case_dir/bin/$cmd" <<EOF
#!/usr/bin/env bash
touch "$marker"
EOF
    chmod +x "$case_dir/bin/$cmd"
  done
  bash "$INSTALLER" --prefix "$PREFIX" --deps=none >/dev/null 2>&1
  [ ! -e "$marker" ]
  [ -x "$PREFIX/bin/dsh-launcher" ]
}

t_invalid_deps_mode() {
  local status
  set +e
  bash "$INSTALLER" --prefix "$PREFIX" --deps=bogus >/dev/null 2>&1
  status=$?
  set -e
  [ "$status" -eq 2 ]
}

t_noninteractive_defaults_user() {
  local out nvm_bin="$HOME/.nvm/versions/node/v26.13.1/bin"
  mkdir -p "$nvm_bin"
  cat >"$nvm_bin/node" <<'EOF'
#!/usr/bin/env bash
echo v26.13.1
EOF
  cat >"$nvm_bin/npm" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  cat >"$nvm_bin/dsh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$nvm_bin"/*
  out=$(bash "$INSTALLER" --prefix "$PREFIX" 2>&1)
  grep -q "using user-local mode" <<<"$out"
  [ -x "$PREFIX/bin/dsh-launcher" ]
}

t_user_reuses_supported_nvm() {
  local nvm_bin="$HOME/.nvm/versions/node/v26.13.1/bin"
  mkdir -p "$nvm_bin"
  cat >"$nvm_bin/node" <<'EOF'
#!/usr/bin/env bash
echo v26.13.1
EOF
  cat >"$nvm_bin/npm" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$NPM_LOG"
EOF
  chmod +x "$nvm_bin/node" "$nvm_bin/npm"
  bash "$INSTALLER" --prefix "$PREFIX" --deps=user >/dev/null 2>&1
  grep -q "install -g @deepseek-ai/dsh" "$NPM_LOG"
}

t_user_skips_dsh_when_present() {
  local nvm_bin="$HOME/.nvm/versions/node/v26.13.1/bin"
  mkdir -p "$nvm_bin"
  cat >"$nvm_bin/node" <<'EOF'
#!/usr/bin/env bash
echo v26.13.1
EOF
  cat >"$nvm_bin/npm" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$NPM_LOG"
EOF
  cat >"$nvm_bin/dsh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$nvm_bin"/*
  bash "$INSTALLER" --prefix "$PREFIX" --deps=user >/dev/null 2>&1
  if grep -q "install -g" "$NPM_LOG"; then
    return 1
  fi
}

t_user_installs_node_when_missing() {
  export NVM_LOG="$case_dir/nvm.log"
  : >"$NVM_LOG"
  mkdir -p "$HOME/.nvm"
  cat >"$HOME/.nvm/nvm.sh" <<'EOF'
nvm() {
  printf '%s\n' "$*" >>"$NVM_LOG"
  if [ "$1" = "install" ]; then
    local bin="$HOME/.nvm/versions/node/v26.13.1/bin"
    mkdir -p "$bin"
    printf '#!/usr/bin/env bash\necho v26.13.1\n' >"$bin/node"
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"$NPM_LOG"\n' >"$bin/npm"
    chmod +x "$bin/node" "$bin/npm"
  fi
}
EOF
  bash "$INSTALLER" --prefix "$PREFIX" --deps=user >/dev/null 2>&1
  grep -q "install 26.13.1" "$NVM_LOG"
  grep -q "install -g @deepseek-ai/dsh" "$NPM_LOG"
}

t_system_installs_all() {
  local old_path=$PATH
  export DSH_NODE_BASE="$case_dir/system"
  make_minbin
  export PATH="$case_dir/minbin"
  bash "$INSTALLER" --prefix "$PREFIX" --deps=system --yes >/dev/null 2>&1
  export PATH="$old_path"
  grep -q "apt-get install -y" "$SUDO_LOG"
  grep -q "util-linux" "$APT_LOG"
  grep -q "node-v26.13.1-linux-x64.tar.xz" "$CURL_LOG"
  grep -q "env PATH=" "$SUDO_LOG"
  grep -q "install -g @deepseek-ai/dsh" "$NPM_LOG"
  [ -x "$DSH_NODE_BASE/bin/node" ]
}

t_system_arm64() {
  local old_path=$PATH
  export DSH_NODE_BASE="$case_dir/system"
  export MOCK_UNAME=aarch64
  export MOCK_ARCH=arm64
  make_minbin
  export PATH="$case_dir/minbin"
  bash "$INSTALLER" --prefix "$PREFIX" --deps=system --yes >/dev/null 2>&1
  export PATH="$old_path"
  grep -q "node-v26.13.1-linux-arm64.tar.xz" "$CURL_LOG"
  [ -x "$DSH_NODE_BASE/bin/node" ]
}

t_system_packages_require_yes() {
  local old_path=$PATH out
  export DSH_NODE_BASE="$case_dir/system"
  make_minbin
  export PATH="$case_dir/minbin"
  out=$(bash "$INSTALLER" --prefix "$PREFIX" --deps=system 2>&1)
  export PATH="$old_path"
  if grep -q "apt-get" "$SUDO_LOG"; then
    return 1
  fi
  grep -q "Run: sudo apt-get" <<<"$out"
}

t_user_bootstraps_nvm_for_system_node() {
  local nvm_bin="$HOME/.nvm/versions/node/v26.13.1/bin"
  cat >"$case_dir/bin/node" <<'EOF'
#!/usr/bin/env bash
echo v26.13.1
EOF
  cat >"$case_dir/bin/npm" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "prefix" ]; then
  echo /usr
  exit 0
fi
printf '%s\n' "$*" >>"$SYSTEM_NPM_LOG"
exit 1
EOF
  chmod +x "$case_dir/bin/node" "$case_dir/bin/npm"
  export SYSTEM_NPM_LOG="$case_dir/system-npm.log"
  : >"$SYSTEM_NPM_LOG"

  mkdir -p "$nvm_bin"
  cat >"$nvm_bin/node" <<'EOF'
#!/usr/bin/env bash
echo v26.13.1
EOF
  cat >"$nvm_bin/npm" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$NPM_LOG"
EOF
  chmod +x "$nvm_bin/node" "$nvm_bin/npm"

  bash "$INSTALLER" --prefix "$PREFIX" --deps=user >/dev/null 2>&1
  grep -q "install -g @deepseek-ai/dsh" "$NPM_LOG"
  [ ! -s "$SYSTEM_NPM_LOG" ]
}

t_new_node_reinstalls_old_dsh() {
  local nvm_bin="$HOME/.nvm/versions/node/v26.13.1/bin"
  cat >"$case_dir/bin/dsh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$case_dir/bin/dsh"

  export NVM_LOG="$case_dir/nvm.log"
  : >"$NVM_LOG"
  mkdir -p "$HOME/.nvm"
  cat >"$HOME/.nvm/nvm.sh" <<'EOF'
nvm() {
  printf '%s\n' "$*" >>"$NVM_LOG"
  if [ "$1" = "install" ]; then
    local bin="$HOME/.nvm/versions/node/v26.13.1/bin"
    mkdir -p "$bin"
    printf '#!/usr/bin/env bash\necho v26.13.1\n' >"$bin/node"
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"$NPM_LOG"\n' >"$bin/npm"
    chmod +x "$bin/node" "$bin/npm"
  fi
}
EOF
  bash "$INSTALLER" --prefix "$PREFIX" --deps=user >/dev/null 2>&1
  grep -q "install -g @deepseek-ai/dsh" "$NPM_LOG"
}

t_nvm_clone_failure_is_clean() {
  local status
  export NVM_DIR="$HOME/.nvm"
  cat >"$case_dir/bin/git" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "$case_dir/bin/git"
  set +e
  bash "$INSTALLER" --prefix "$PREFIX" --deps=user >/dev/null 2>&1
  status=$?
  set -e
  [ "$status" -eq 1 ]
  [ ! -e "$NVM_DIR" ]
}

t_browser_missing_warns() {
  local old_path=$PATH out
  export DSH_NODE_BASE="$case_dir/system"
  make_minbin
  export PATH="$case_dir/minbin"
  out=$(bash "$INSTALLER" --prefix "$PREFIX" --deps=none 2>&1)
  export PATH="$old_path"
  grep -q "No browser found" <<<"$out"
}

t_interactive_prompt_skip() {
  local old_path=$PATH out
  export DSH_NODE_BASE="$case_dir/system"
  make_minbin
  if ! command -v script >/dev/null 2>&1; then
    export PATH="$old_path"
    return 1
  fi
  out=$(printf '3\n' | script -qec "env PATH='$case_dir/minbin' bash '$INSTALLER' --prefix '$PREFIX'" /dev/null 2>&1)
  export PATH="$old_path"
  grep -q "Choice \[1\]" <<<"$out"
  grep -q "Installed DSH" <<<"$out"
  [ -x "$PREFIX/bin/dsh-launcher" ]
}

t_install_dsh_flag() {
  cat >"$case_dir/bin/npm" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$NPM_LOG"
EOF
  chmod +x "$case_dir/bin/npm"
  install_app --install-dsh
  grep -q "install -g @deepseek-ai/dsh" "$NPM_LOG"
}

run_case "help exits 0 and prints usage" t_help
run_case "install creates launcher, desktop file, icons" t_install_files
run_case "second install is idempotent" t_idempotent
run_case "missing dsh prints npm hint but installs" t_missing_dsh_hint
run_case "relative prefix exits 2" t_relative_prefix
run_case "unknown flag exits 2" t_unknown_flag
run_case "refuses to run as root" t_refuses_root
run_case "desktop Exec points at installed launcher" t_update_desktop_exec
run_case "uninstall removes only owned files" t_uninstall_owned_only
run_case "uninstall preserves ~/.dsh" t_uninstall_preserves_dsh_home
run_case "legacy launcher is backed up and replaced" t_legacy_replaced
run_case "--keep-legacy leaves legacy files alone" t_keep_legacy
run_case "custom prefix leaves the real menu alone" t_custom_prefix_keeps_legacy
run_case "legacy icons are backed up and removed" t_legacy_icons_removed
run_case "XDG_DATA_HOME is honored for the default prefix" t_xdg_data_home
run_case "prefix with spaces produces a quoted Exec" t_spaced_prefix
run_case "icon cache is refreshed when available" t_icon_cache_refresh
run_case "old Node version warns" t_node_old_warns
run_case "supported Node version does not warn" t_node_ok_no_warning
run_case "piped install fails with a clear message" t_piped_install_fails
run_case "--deps=none makes no network calls" t_no_deps_skips_network
run_case "invalid --deps mode exits 2" t_invalid_deps_mode
run_case "non-interactive run defaults to user mode" t_noninteractive_defaults_user
run_case "user mode reuses a supported nvm Node" t_user_reuses_supported_nvm
run_case "user mode skips dsh when already present" t_user_skips_dsh_when_present
run_case "user mode installs Node when missing" t_user_installs_node_when_missing
run_case "user mode avoids an unwritable system npm" t_user_bootstraps_nvm_for_system_node
run_case "new Node reinstalls an older dsh" t_new_node_reinstalls_old_dsh
run_case "failed nvm clone leaves no partial directory" t_nvm_clone_failure_is_clean
run_case "system mode installs packages, Node, and dsh" t_system_installs_all
run_case "system mode maps aarch64 to linux-arm64" t_system_arm64
run_case "system packages need --yes without a TTY" t_system_packages_require_yes
run_case "missing browser warns without installing" t_browser_missing_warns
run_case "interactive prompt can skip dependencies" t_interactive_prompt_skip
run_case "--install-dsh runs npm install -g" t_install_dsh_flag

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

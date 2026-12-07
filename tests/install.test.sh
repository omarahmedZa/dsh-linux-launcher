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
  if (set -Eeuo pipefail; new_env; trap cleanup_case EXIT; "$@"); then
    printf 'PASS %s\n' "$name"
    pass=$((pass + 1))
  else
    printf 'FAIL %s\n' "$name"
    fail=$((fail + 1))
  fi
}

install_app() {
  bash "$INSTALLER" --prefix "$PREFIX" "$@"
}

assert_files() {
  [ -x "$PREFIX/bin/dsh-launcher" ]
  [ -f "$PREFIX/share/applications/dsh.desktop" ]
  [ -f "$PREFIX/share/icons/hicolor/scalable/apps/dsh.svg" ]
  [ -f "$PREFIX/share/icons/hicolor/512x512/apps/dsh.png" ]
  [ "$(stat -c '%a' "$PREFIX/share/applications/dsh.desktop")" = "644" ]
}

t_help() {
  bash "$INSTALLER" --help | grep -q "Usage: install.sh"
}

t_install_files() {
  install_app
  assert_files
  grep -qx "Exec=$PREFIX/bin/dsh-launcher" "$PREFIX/share/applications/dsh.desktop"
  grep -qx "Icon=dsh" "$PREFIX/share/applications/dsh.desktop"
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
  install_app
  grep -qx "Exec=$PREFIX/bin/dsh-launcher" "$PREFIX/share/applications/dsh.desktop"
  grep -qx "Exec=$PREFIX/bin/dsh-launcher --stop" "$PREFIX/share/applications/dsh.desktop"
}

t_uninstall_owned_only() {
  install_app
  mkdir -p "$PREFIX/bin" "$HOME/.dsh/sessions"
  : >"$PREFIX/bin/unrelated-tool"
  : >"$HOME/.dsh/sessions/keep-me"
  bash "$INSTALLER" --prefix "$PREFIX" --uninstall
  [ ! -e "$PREFIX/bin/dsh-launcher" ]
  [ ! -e "$PREFIX/share/applications/dsh.desktop" ]
  [ ! -e "$PREFIX/share/icons/hicolor/scalable/apps/dsh.svg" ]
  [ ! -e "$PREFIX/share/icons/hicolor/512x512/apps/dsh.png" ]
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
  mkdir -p "$HOME/.local/bin" "$XDG_DATA_HOME/applications"
  : >"$HOME/.local/bin/deepseek-harness"
  : >"$XDG_DATA_HOME/applications/deepseek-harness.desktop"
  install_app
  [ ! -e "$HOME/.local/bin/deepseek-harness" ]
  [ ! -e "$XDG_DATA_HOME/applications/deepseek-harness.desktop" ]
  ls "$HOME/.local/bin"/deepseek-harness.bak-* >/dev/null
  ls "$XDG_DATA_HOME/applications"/deepseek-harness.desktop.bak-* >/dev/null
  [ -f "$PREFIX/share/applications/dsh.desktop" ]
}

t_keep_legacy() {
  PREFIX="$HOME/.local"
  export PREFIX
  mkdir -p "$HOME/.local/bin" "$XDG_DATA_HOME/applications"
  : >"$HOME/.local/bin/deepseek-harness"
  : >"$XDG_DATA_HOME/applications/deepseek-harness.desktop"
  install_app --keep-legacy
  [ -e "$HOME/.local/bin/deepseek-harness" ]
  [ -e "$XDG_DATA_HOME/applications/deepseek-harness.desktop" ]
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
run_case "--install-dsh runs npm install -g" t_install_dsh_flag

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

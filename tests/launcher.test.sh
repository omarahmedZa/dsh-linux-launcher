#!/usr/bin/env bash
# Test suite for bin/dsh-launcher. Runs against a fake dsh on a private
# HOME/PATH so the real server and ~/.dsh are never touched.

set -uo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
LAUNCHER="$ROOT/bin/dsh-launcher"
HELPERS="$ROOT/tests/helpers"

pass=0
fail=0
case_dir=""

new_env() {
  case_dir=$(mktemp -d)
  export HOME="$case_dir/home"
  export XDG_STATE_HOME="$case_dir/state"
  export BROWSER_LOG="$case_dir/browser.log"
  export FAKE_DSH_COUNT="$case_dir/dsh-count"
  export FAKE_PORT
  FAKE_PORT=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()' 2>/dev/null) \
    || FAKE_PORT=$((30000 + RANDOM % 20000))
  mkdir -p "$HOME" "$case_dir/bin" "$XDG_STATE_HOME"
  : >"$BROWSER_LOG"
  : >"$FAKE_DSH_COUNT"
  ln -s "$HELPERS/fake-dsh" "$case_dir/bin/dsh"
  export BROWSER="$HELPERS/fake-browser"
  export PATH="$case_dir/bin:/usr/bin:/bin"
  export NVM_DIR="$HOME/.nvm"
}

cleanup_case() {
  "$LAUNCHER" --stop >/dev/null 2>&1 || true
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

dsh_calls() {
  wc -l <"$FAKE_DSH_COUNT"
}

browser_calls() {
  wc -l <"$BROWSER_LOG"
}

t_help() {
  local out
  out=$("$LAUNCHER" --help 2>&1)
  grep -q "Usage: dsh-launcher" <<<"$out"
}

t_unknown_flag() {
  local status
  set +e
  "$LAUNCHER" --wat >/dev/null 2>&1
  status=$?
  set -e
  [ "$status" -eq 2 ]
}

t_status_stopped() {
  local out status
  set +e
  out=$("$LAUNCHER" --status 2>&1)
  status=$?
  set -e
  [ "$status" -eq 1 ]
  grep -qi "not running" <<<"$out"
}

t_missing_dsh() {
  local out status
  set +e
  out=$(PATH=/usr/bin:/bin HOME="$HOME" NVM_DIR="$HOME/.nvm" "$LAUNCHER" 2>&1)
  status=$?
  set -e
  [ "$status" -eq 1 ]
  grep -q "npm install -g @deepseek-ai/dsh" <<<"$out"
}

t_stop_idle() {
  "$LAUNCHER" --stop
}

t_start() {
  "$LAUNCHER" >/dev/null
  [ "$(dsh_calls)" -eq 1 ]
  grep -qx "http://127.0.0.1:$FAKE_PORT/?token=test" "$BROWSER_LOG"
  [ -s "$XDG_STATE_HOME/dsh/web.url" ]
  [ "$(stat -c '%a' "$XDG_STATE_HOME/dsh/web.url")" = "600" ]
  "$LAUNCHER" --status | grep -q "running"
}

t_second_launch_reuses() {
  "$LAUNCHER" >/dev/null
  "$LAUNCHER" >/dev/null
  [ "$(dsh_calls)" -eq 1 ]
  [ "$(browser_calls)" -eq 2 ]
}

t_parallel_launch() {
  local a b sa sb
  set +e
  "$LAUNCHER" >/dev/null 2>&1 &
  a=$!
  "$LAUNCHER" >/dev/null 2>&1 &
  b=$!
  wait "$a"
  sa=$?
  wait "$b"
  sb=$?
  set -e
  [ "$sa" -eq 0 ]
  [ "$sb" -eq 0 ]
  [ "$(dsh_calls)" -eq 1 ]
}

t_dead_url_not_reused() {
  local pid starttime i
  "$LAUNCHER" >/dev/null
  read -r pid starttime <"$XDG_STATE_HOME/dsh/web.pid"
  kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
  for i in $(seq 1 30); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  "$LAUNCHER" >/dev/null
  [ "$(dsh_calls)" -eq 2 ]
}

t_stale_pid_not_killed() {
  local victim
  sleep 60 &
  victim=$!
  mkdir -p "$XDG_STATE_HOME/dsh"
  printf '%s 0\n' "$victim" >"$XDG_STATE_HOME/dsh/web.pid"
  "$LAUNCHER" --stop
  kill -0 "$victim"
  kill "$victim" 2>/dev/null || true
  wait "$victim" 2>/dev/null || true
  [ ! -e "$XDG_STATE_HOME/dsh/web.pid" ]
}

t_nvm_only_path() {
  local nvm_bin="$HOME/.nvm/versions/node/v26.13.1/bin"
  mkdir -p "$nvm_bin"
  ln -s "$HELPERS/fake-dsh" "$nvm_bin/dsh"
  export PATH="/usr/bin:/bin"
  "$LAUNCHER" >/dev/null
  [ "$(dsh_calls)" -eq 1 ]
}

run_case "help exits 0 and prints usage" t_help
run_case "unknown flag exits 2" t_unknown_flag
run_case "status without server exits 1" t_status_stopped
run_case "missing dsh exits 1 with install hint" t_missing_dsh
run_case "stop without server is harmless" t_stop_idle
run_case "starts, records pid/url, opens browser" t_start
run_case "second launch reuses instance" t_second_launch_reuses
run_case "parallel launches start one server" t_parallel_launch
run_case "dead url is not reused" t_dead_url_not_reused
run_case "stale pid is not killed" t_stale_pid_not_killed
run_case "nvm-only PATH resolves dsh" t_nvm_only_path

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

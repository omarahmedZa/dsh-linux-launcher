#!/usr/bin/env bash
# Test suite for bin/dsh-launcher. Runs against a fake dsh on a private
# HOME/PATH so the real server and ~/.dsh are never touched.

set -uo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
LAUNCHER="$ROOT/bin/dsh-launcher"
HELPERS="$ROOT/tests/helpers"

if ! command -v python3 >/dev/null 2>&1; then
  echo "python3 is required to run these tests" >&2
  exit 1
fi

pass=0
fail=0
case_dir=""
AUTH_PID=""

new_env() {
  case_dir=$(mktemp -d)
  export HOME="$case_dir/home"
  export XDG_STATE_HOME="$case_dir/state"
  export BROWSER_LOG="$case_dir/browser.log"
  export FAKE_DSH_COUNT="$case_dir/dsh-count"
  export FAKE_DSH_PIDFILE="$case_dir/dsh-pid"
  export FAKE_DSH_PATH_LOG="$case_dir/dsh-paths"
  export FAKE_DSH_MODE=ok
  export FAKE_DSH_DELAY=0
  export DSH_LAUNCH_TIMEOUT=30
  export FAKE_PORT
  FAKE_PORT=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()' 2>/dev/null) \
    || FAKE_PORT=$((30000 + RANDOM % 20000))
  export AUTH_PORT
  AUTH_PORT=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()' 2>/dev/null) \
    || AUTH_PORT=$((FAKE_PORT + 1))
  mkdir -p "$HOME" "$case_dir/bin" "$XDG_STATE_HOME"
  : >"$BROWSER_LOG"
  : >"$FAKE_DSH_COUNT"
  : >"$FAKE_DSH_PATH_LOG"
  ln -s "$HELPERS/fake-dsh" "$case_dir/bin/dsh"
  export BROWSER="$HELPERS/fake-browser"
  export PATH="$case_dir/bin:/usr/bin:/bin"
  export NVM_DIR="$HOME/.nvm"
}

cleanup_case() {
  "$LAUNCHER" --stop >/dev/null 2>&1 || true
  [ -z "$AUTH_PID" ] || kill "$AUTH_PID" 2>/dev/null || true
  if [ -s "$FAKE_DSH_PIDFILE" ]; then
    kill "$(cat "$FAKE_DSH_PIDFILE")" 2>/dev/null || true
  fi
  if [ -n "${FAKE_DSH_DETACHED_PID:-}" ] && [ -s "$FAKE_DSH_DETACHED_PID" ]; then
    kill "$(cat "$FAKE_DSH_DETACHED_PID")" 2>/dev/null || true
  fi
  rm -rf "$case_dir"
}

run_case() {
  local name=$1
  shift
  local status
  AUTH_PID=""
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

dsh_calls() {
  wc -l <"$FAKE_DSH_COUNT"
}

browser_calls() {
  wc -l <"$BROWSER_LOG"
}

proc_starttime() {
  local pid=$1 stat rest
  [ -r "/proc/$pid/stat" ] || return 1
  stat=$(<"/proc/$pid/stat") || return 1
  rest=${stat##*) }
  # shellcheck disable=SC2086
  set -- $rest
  printf '%s\n' "${20:-}"
}

boot_id() {
  cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown
}

wait_for_death() {
  local pid=$1
  for _ in $(seq 1 40); do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 0.05
  done
  return 1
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
  out=$(PATH=/usr/bin:/bin "$LAUNCHER" 2>&1)
  status=$?
  set -e
  [ "$status" -eq 1 ]
  grep -q "npm install -g @deepseek-ai/dsh" <<<"$out"
  grep -q "Node 24.22.3" <<<"$out"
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
  [ "$(stat -c '%a' "$XDG_STATE_HOME/dsh/web.log")" = "600" ]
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
  export FAKE_DSH_DELAY=1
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
  local pid
  "$LAUNCHER" >/dev/null
  read -r pid _ <"$XDG_STATE_HOME/dsh/web.pid"
  kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
  wait_for_death "$pid" || true
  "$LAUNCHER" >/dev/null
  [ "$(dsh_calls)" -eq 2 ]
}

t_stale_pid_not_killed() {
  local victim
  sleep 60 &
  victim=$!
  mkdir -p "$XDG_STATE_HOME/dsh"
  printf '%s 0 wrong-boot-id\n' "$victim" >"$XDG_STATE_HOME/dsh/web.pid"
  "$LAUNCHER" --stop
  kill -0 "$victim"
  kill "$victim" 2>/dev/null || true
  wait "$victim" 2>/dev/null || true
  [ ! -e "$XDG_STATE_HOME/dsh/web.pid" ]
}

t_boot_mismatch_not_killed() {
  local victim start
  sleep 60 &
  victim=$!
  start=$(proc_starttime "$victim")
  [ -n "$start" ]
  mkdir -p "$XDG_STATE_HOME/dsh"
  printf '%s %s wrong-boot-id\n' "$victim" "$start" >"$XDG_STATE_HOME/dsh/web.pid"
  "$LAUNCHER" --stop
  kill -0 "$victim"
  kill "$victim" 2>/dev/null || true
  wait "$victim" 2>/dev/null || true
}

t_legacy_pid_file_not_killed() {
  local victim start
  sleep 60 &
  victim=$!
  start=$(proc_starttime "$victim")
  [ -n "$start" ]
  mkdir -p "$XDG_STATE_HOME/dsh"
  printf '%s %s\n' "$victim" "$start" >"$XDG_STATE_HOME/dsh/web.pid"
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

t_nvm_prefers_newest() {
  local v20="$HOME/.nvm/versions/node/v20.0.0/bin"
  local v26="$HOME/.nvm/versions/node/v26.13.1/bin"
  mkdir -p "$v20" "$v26"
  ln -s "$HELPERS/fake-dsh" "$v20/dsh"
  ln -s "$HELPERS/fake-dsh" "$v26/dsh"
  export PATH="/usr/bin:/bin"
  "$LAUNCHER" >/dev/null
  grep -q "v26.13.1/bin/dsh" "$FAKE_DSH_PATH_LOG"
}

t_nvm_default_does_not_win() {
  local root="$HOME/.nvm"
  local v20="$root/versions/node/v20.0.0/bin"
  local v26="$root/versions/node/v26.13.1/bin"
  mkdir -p "$v20" "$v26"
  ln -s "$HELPERS/fake-dsh" "$v20/dsh"
  ln -s "$HELPERS/fake-dsh" "$v26/dsh"
  cat >"$root/nvm.sh" <<EOF
PATH="$v20:\$PATH"
EOF
  export PATH="/usr/bin:/bin"
  "$LAUNCHER" >/dev/null
  grep -q "v26.13.1/bin/dsh" "$FAKE_DSH_PATH_LOG"
}

t_dsh_dies_before_url() {
  local out status
  export FAKE_DSH_MODE=fail
  set +e
  out=$("$LAUNCHER" 2>&1)
  status=$?
  set -e
  [ "$status" -eq 1 ]
  grep -q "Failed to start. See" <<<"$out"
  [ ! -e "$XDG_STATE_HOME/dsh/web.url" ]
  [ "$(browser_calls)" -eq 0 ]
}

t_error_url_not_poisoned() {
  local out status pid
  export FAKE_DSH_MODE=error-url
  export DSH_LAUNCH_TIMEOUT=2
  set +e
  out=$("$LAUNCHER" 2>&1)
  status=$?
  set -e
  [ "$status" -eq 1 ]
  [ ! -e "$XDG_STATE_HOME/dsh/web.url" ]
  [ "$(browser_calls)" -eq 0 ]
  pid=$(cat "$FAKE_DSH_PIDFILE")
  wait_for_death "$pid"
}

t_timeout_kills_orphan() {
  local status pid
  export FAKE_DSH_MODE=hang
  export DSH_LAUNCH_TIMEOUT=2
  set +e
  "$LAUNCHER" >/dev/null 2>&1
  status=$?
  set -e
  [ "$status" -eq 1 ]
  [ ! -e "$XDG_STATE_HOME/dsh/web.pid" ]
  [ ! -e "$XDG_STATE_HOME/dsh/web.url" ]
  pid=$(cat "$FAKE_DSH_PIDFILE")
  wait_for_death "$pid"
}

t_unauthorized_url_not_reused() {
  local srv code out status
  python3 -c '
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(401)
        self.end_headers()
    def log_message(self, *args):
        pass
HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
' "$AUTH_PORT" &
  srv=$!
  AUTH_PID=$srv
  for _ in $(seq 1 50); do
    code=$(curl -s -o /dev/null -m 1 -w '%{http_code}' "http://127.0.0.1:$AUTH_PORT/?token=test" 2>/dev/null || true)
    [ "$code" = "401" ] && break
    sleep 0.1
  done
  [ "$code" = "401" ]
  mkdir -p "$XDG_STATE_HOME/dsh"
  printf '%s %s %s\n' "$srv" "$(proc_starttime "$srv")" "$(boot_id)" >"$XDG_STATE_HOME/dsh/web.pid"
  printf 'http://127.0.0.1:%s/?token=test\n' "$AUTH_PORT" >"$XDG_STATE_HOME/dsh/web.url"
  chmod 600 "$XDG_STATE_HOME/dsh/web.pid" "$XDG_STATE_HOME/dsh/web.url"

  set +e
  out=$("$LAUNCHER" --status 2>&1)
  status=$?
  set -e
  [ "$status" -eq 1 ]
  grep -qi "not running" <<<"$out"

  "$LAUNCHER" >/dev/null
  [ "$(dsh_calls)" -eq 1 ]
  grep -qx "http://127.0.0.1:$FAKE_PORT/?token=test" "$BROWSER_LOG"
  kill "$srv" 2>/dev/null || true
  AUTH_PID=""
}

t_reuse_without_dsh() {
  "$LAUNCHER" >/dev/null
  rm -f "$case_dir/bin/dsh"
  if command -v dsh >/dev/null 2>&1; then
    return 1
  fi
  "$LAUNCHER" >/dev/null
  [ "$(browser_calls)" -eq 2 ]
  [ "$(dsh_calls)" -eq 1 ]
}

t_browser_failure_prints_url() {
  local out
  export FAKE_BROWSER_FAIL=1
  out=$("$LAUNCHER" 2>&1)
  grep -q "Could not open a browser" <<<"$out"
  grep -q "http://127.0.0.1:$FAKE_PORT/?token=test" <<<"$out"
}

t_log_rotated() {
  "$LAUNCHER" >/dev/null
  "$LAUNCHER" --stop
  "$LAUNCHER" >/dev/null
  [ -f "$XDG_STATE_HOME/dsh/web.log.1" ]
}

t_stop_detached_child() {
  local detached
  export FAKE_DSH_MODE=detach
  export FAKE_DSH_DETACHED_PID="$case_dir/detached.pid"
  "$LAUNCHER" >/dev/null
  detached=$(cat "$FAKE_DSH_DETACHED_PID")
  "$LAUNCHER" --stop
  wait_for_death "$detached"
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
run_case "boot-id mismatch is not killed" t_boot_mismatch_not_killed
run_case "legacy pid file without boot id is not killed" t_legacy_pid_file_not_killed
run_case "nvm-only PATH resolves dsh" t_nvm_only_path
run_case "nvm prefers the newest Node" t_nvm_prefers_newest
run_case "nvm.sh default does not override the newest Node" t_nvm_default_does_not_win
run_case "dsh dying before a URL fails fast" t_dsh_dies_before_url
run_case "a non-DSH URL in the log is not poisoned" t_error_url_not_poisoned
run_case "timeout stops the orphan process" t_timeout_kills_orphan
run_case "a 401 URL is not reused" t_unauthorized_url_not_reused
run_case "reuse works without dsh on PATH" t_reuse_without_dsh
run_case "browser failure still prints the URL" t_browser_failure_prints_url
run_case "log is rotated on restart" t_log_rotated
run_case "stop kills a detached child" t_stop_detached_child

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

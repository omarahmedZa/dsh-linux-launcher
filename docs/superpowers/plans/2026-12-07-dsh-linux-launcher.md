# DSH Linux Launcher Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship a public Linux repo whose installer puts a working "DSH" browser launcher in the applications menu and search.

**Architecture:** A single Bash launcher owns the server lifecycle: it reuses a live instance, otherwise starts `dsh web --no-open` under a lock, parses the tokenized URL from the log, verifies it, and opens it. A Bash installer copies the launcher, icon, and a rendered `.desktop` file into XDG user directories, cleans up the legacy ad-hoc entry, and supports uninstall. Shell tests exercise the launcher against a fake `dsh` binary.

**Tech Stack:** Bash 5+, coreutils, `flock`, `curl`, `xdg-open`, `notify-send`, `.desktop` entries, shellcheck, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-07-dsh-linux-launcher-design.md`

## Global Constraints

- No `sudo`; installer refuses to run as root and writes only under the chosen prefix.
- Never modify `~/.dsh` or user sessions/credentials.
- State lives in `${XDG_STATE_HOME:-$HOME/.local/state}/dsh`; `web.url` is created `0600`.
- Default prefix `$HOME/.local`; `--prefix` must be an absolute path.
- App name **DSH**, binary `dsh-launcher`, desktop file `dsh.desktop`.
- Repo `omarahmedZa/dsh-linux-launcher`, public, MIT, branch `main`.
- Node requirement: 24.22.3+ (24.x) or 26.13.1+ (26.x); exact wording lives in the launcher error text.
- No duplicate entries: the installer replaces legacy `deepseek-harness` files after backing them up.

## Review Focus

- Concurrent double-click launches one server, not two (flock across reuse/start).
- `dsh` dies before printing a URL: launcher must fail with the log path, not hang 120 s.
- Stale `web.pid`/`web.url` from a reboot or crash: no `kill` of an unrelated PID, no reuse of a dead URL.
- Desktop session with nvm only: `dsh` resolves without shell rc.
- Piped installer / non-interactive run: no prompts, no `read`, clear exit codes.
- URL contains a query token: parsing must capture the whole URL and never echo it into world-readable files.

---

### Task 1: Repository skeleton and launcher core

**Files:**
- Create: `bin/dsh-launcher`
- Create: `tests/helpers/fake-dsh` (fixture executable)
- Create: `tests/launcher.test.sh`
- Create: `LICENSE`, `.gitignore`

**Interfaces:**
- `dsh-launcher [--stop|--status|--foreground|--help]`
- Exit `0` on success, `1` on failure/unavailable, `2` on usage error.
- State paths: `STATE_DIR/web.pid`, `STATE_DIR/web.url`, `STATE_DIR/web.log`, `STATE_DIR/launch.lock`.

- [ ] **Step 1: Write the failing tests**

`tests/launcher.test.sh` uses a temp `HOME`, prepends `tests/helpers` to `PATH`, and asserts:

```bash
run_case "help exits 0 and prints usage"         launcher --help            # status 0, output contains "Usage: dsh-launcher"
run_case "unknown flag exits 2"                  launcher --wat             # status 2
run_case "status without server exits 1"         launcher --status          # status 1, output contains "not running"
run_case "missing dsh exits 1 with install hint" env PATH=/usr/bin:/bin launcher  # status 1, stderr contains "npm install -g @deepseek-ai/dsh"
run_case "stop without server is harmless"       launcher --stop            # status 0
run_case "starts, records pid/url, opens browser" launcher                  # status 0, fake-dsh called once, xdg-open got "http://127.0.0.1:3080/?token=test"
run_case "second launch reuses instance"         launcher; launcher         # status 0, fake-dsh called once
run_case "parallel launches start one server"    launcher & launcher & wait # status 0 both, fake-dsh called once
run_case "dead url is not reused"                stop fake server; launcher # fake-dsh called again
run_case "stale pid is not killed"               write bogus pid 999999; launcher --stop  # status 0, pid file removed, kill not attempted on live process
run_case "nvm-only PATH resolves dsh"            PATH without dsh + fake nvm tree containing bin/dsh  # status 0, fake-dsh called
```

Test harness rules: case names go to stdout, each case runs in its own subshell, cleanup kills any fake server, and the suite exits nonzero if any case fails.

- [ ] **Step 2: Run tests to verify they fail**

Run: `bash tests/launcher.test.sh`
Expected: FAIL because `bin/dsh-launcher` is missing.

- [ ] **Step 3: Implement `bin/dsh-launcher`**

Behavior pinned by the tests:

- Resolve `STATE_DIR` from `XDG_STATE_HOME` or `$HOME/.local/state`, `mkdir -p`, `chmod 700`.
- `--help` prints usage and the four flags; unknown flags print usage to stderr and exit 2.
- `--status` is running when `web.pid` is alive **and** `web.url` answers non-`000` within 2 s; prints `running (pid N): URL` or `not running`.
- `--stop` kills the saved PID's process group (`setsid` start means `kill -- -PID`), waits up to 5 s, then `TERM`→`KILL`; clears state; always exit 0 when nothing runs. Never signal a PID that is not alive; after clearing, PID reuse must not be able to match.
- `--foreground` execs `dsh web --no-open`.
- Default path takes `flock 9` for the whole reuse/start decision. If `web.url` is live, `xdg-open` it and exit 0.
- Start: `setsid dsh web --no-open >>web.log 2>&1 &`, save `$!`, poll the log every 0.5 s up to 120 s for the first `https?://\S+`; break early if the PID dies. Verify with `curl -s -o /dev/null -w '%{http_code}' -m 2`.
- Persist URL with `umask 077` / `chmod 600`; truncate the log per start.
- nvm: if `dsh` is absent, source `$NVM_DIR/nvm.sh`, then test `$HOME/.nvm/versions/node/*/bin/dsh`; export that bin dir.
- Failure: `notify-send "DSH" "Failed to start. See $LOG"` when available, print the same to stderr, remove pid/url, exit 1.
- Browser: `${BROWSER:-xdg-open}` so tests can inject a recorder.

- [ ] **Step 4: Create `tests/helpers/fake-dsh`**

A POSIX shell script that, for `web --no-open`, writes `http://127.0.0.1:<FAKE_PORT>/?token=test` to stdout, then serves that URL with `python3 -m http.server FAKE_PORT` (or sleeps if python3 is absent) until killed. Test harness sets `FAKE_PORT` to a free port and points `BROWSER` at `tests/helpers/fake-browser`, which appends `$1` to `$BROWSER_LOG`.

- [ ] **Step 5: Run tests to verify they pass**

Run: `bash tests/launcher.test.sh`
Expected: PASS, all cases.

- [ ] **Step 6: Write `LICENSE` (MIT, copyright 2026 omarahmedZa) and `.gitignore` (`*.bak-*`, `.shellcheck-cache/`)**

- [ ] **Step 7: Commit**

```bash
git init -b main
git add bin/dsh-launcher tests LICENSE .gitignore
git commit -m "feat: add DSH browser launcher with lifecycle flags"
```

### Task 2: Desktop asset, icon, and `--stop` desktop action

**Files:**
- Create: `desktop/dsh.desktop.in`
- Create: `icons/dsh.svg`, `icons/dsh-512.png`
- Create: `tests/desktop.test.sh`

**Interfaces:**
- Template tokens: `@EXEC@` (absolute launcher path), `@ICON@` (icon name `dsh`), `@VERSION@`.
- Desktop actions: `Stop` → `@EXEC@ --stop`.

- [ ] **Step 1: Write the failing test**

`tests/desktop.test.sh` renders the template with a temp prefix and asserts: `desktop-file-validate` passes (when installed); the file has `Type=Application`, `Name=DSH`, `Exec=/abs/path/dsh-launcher`, `Icon=dsh`, `Terminal=false`, `Categories=Development;`, `Keywords=deepseek;harness;dsh;ai;agent;`, and a `[Desktop Action Stop]` whose `Exec` ends in `--stop`; no `@` tokens remain.

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/desktop.test.sh`
Expected: FAIL because the template is missing.

- [ ] **Step 3: Write `desktop/dsh.desktop.in`**

Include `Comment=Unofficial Linux launcher for DeepSeek Harness`, `StartupNotify=false`, `Actions=Stop;`, and the stop action with `Name=Stop DSH`.

- [ ] **Step 4: Add icons**

Copy the upstream MIT-licensed DeepSeek whale SVG and 512px PNG into `icons/dsh.svg` / `icons/dsh-512.png`; verify with `file` that the PNG is 512x512 RGBA.

- [ ] **Step 5: Run test to verify it passes**

Run: `bash tests/desktop.test.sh`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add desktop/dsh.desktop.in icons tests/desktop.test.sh
git commit -m "feat: add desktop entry template and icons"
```

### Task 3: Installer and uninstaller

**Files:**
- Create: `install.sh`
- Create: `tests/install.test.sh`

**Interfaces:**
- `install.sh [--prefix DIR] [--install-dsh] [--keep-legacy] [--uninstall] [--help]`
- Owned paths: `$PREFIX/bin/dsh-launcher`, `$PREFIX/share/applications/dsh.desktop`, `$PREFIX/share/icons/hicolor/scalable/apps/dsh.svg`, `$PREFIX/share/icons/hicolor/512x512/apps/dsh.png`.

- [ ] **Step 1: Write the failing tests**

`tests/install.test.sh` runs every case against a fresh temp prefix and temp HOME:

```text
install creates launcher (executable), desktop file, both icons
installed desktop Exec points at the temp prefix launcher
second install succeeds and is idempotent
missing dsh prints exact npm install hint but still installs
--uninstall removes only owned files, leaves unrelated files intact
--uninstall preserves ~/.dsh
--prefix relative path exits 2
running as root exits 1 (simulate with a PATH shim for id)
legacy ~/.local/bin/deepseek-harness and deepseek-harness.desktop are backed up and removed
--keep-legacy leaves legacy files alone
```

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/install.test.sh`
Expected: FAIL because `install.sh` is missing.

- [ ] **Step 3: Implement `install.sh`**

Pinned behavior: `set -euo pipefail`; resolve repo root from `$0`; reject root; render template via `sed` with escaped paths; `install -Dm755` / `-Dm644`; legacy cleanup only for the two known filenames, backing up as `<name>.bak-<YYYYmmddHHMMSS>`; refresh caches when available; `--install-dsh` runs `npm install -g @deepseek-ai/dsh` only after a `command -v npm` check; uninstall runs `dsh-launcher --stop` before removing files; print the menu name and how to launch.

- [ ] **Step 4: Run test to verify it passes**

Run: `bash tests/install.test.sh`
Expected: PASS, all cases.

- [ ] **Step 5: Manual sandbox install**

Run: `./install.sh --prefix /tmp/dsh-prefix-test && /tmp/dsh-prefix-test/bin/dsh-launcher --status; ./install.sh --prefix /tmp/dsh-prefix-test --uninstall`
Expected: status exits 1 "not running"; uninstall removes the tree's owned files.

- [ ] **Step 6: Commit**

```bash
git add install.sh tests/install.test.sh
git commit -m "feat: add idempotent Linux installer and uninstaller"
```

### Task 4: README, CI, and repo documentation

**Files:**
- Create: `README.md`
- Create: `.github/workflows/ci.yml`
- Create: `docs/superpowers/specs/2026-12-07-dsh-linux-launcher-design.md` (already present)
- Create: `docs/superpowers/plans/2026-12-07-dsh-linux-launcher.md` (this plan)

- [ ] **Step 1: Write `README.md`**

Sections: what it is, requirements (Node 24.22.3+/26.13.1+, dsh), install (`git clone` + `./install.sh`), first run, menu/search name **DSH**, flags, uninstall, how it works, troubleshooting (nvm, logs at `~/.local/state/dsh/web.log`), uninstall data note (`~/.dsh` untouched), trademark/attribution note (unofficial, icon from upstream MIT repo, DSH/DeepSeek marks belong to DeepSeek), license.

- [ ] **Step 2: Write `.github/workflows/ci.yml`**

On `push` and `pull_request`: Ubuntu latest; `bash -n` on both scripts; install shellcheck and desktop-file-utils; run `shellcheck bin/dsh-launcher install.sh tests/*.sh`; render the desktop template and run `desktop-file-validate`; run both test suites.

- [ ] **Step 3: Verify locally**

Run: `bash -n bin/dsh-launcher install.sh tests/*.sh && shellcheck bin/dsh-launcher install.sh tests/*.sh && bash tests/launcher.test.sh && bash tests/desktop.test.sh && bash tests/install.test.sh`
Expected: no syntax/shellcheck errors, all suites PASS.

- [ ] **Step 4: Commit**

```bash
git add README.md .github/workflows/ci.yml docs
git commit -m "docs: add README, CI, and design records"
```

### Task 5: Real install and GitHub publication

**Files:**
- Modify: none

- [ ] **Step 1: Real install into `~/.local`**

Run: `./install.sh`
Expected: installed to `~/.local/bin/dsh-launcher`, menu entry `dsh.desktop`, legacy `deepseek-harness` files backed up. Verify `gtk-launch dsh` starts the server and opens the browser; `dsh-launcher --status` prints the tokenized URL; `dsh-launcher --stop` stops it.

- [ ] **Step 2: Verify search/menu registration**

Run: `desktop-file-validate ~/.local/share/applications/dsh.desktop && update-desktop-database ~/.local/share/applications`
Expected: validation clean; `ls ~/.local/share/applications/dsh.desktop` exists; no `deepseek-harness.desktop` remains.

- [ ] **Step 3: Create the GitHub repository and push**

Run: `gh repo create omarahmedZa/dsh-linux-launcher --public --source=. --description "Unofficial Linux launcher and installer for DeepSeek Harness (dsh) — launch it from your apps menu" --push`
Expected: push succeeds; `gh repo view omarahmedZa/dsh-linux-launcher --json visibility,defaultBranchRef` shows `PUBLIC` and `main`.

- [ ] **Step 4: Verify a fresh clone**

Run: `cd /tmp && rm -rf dsh-clone-check && git clone https://github.com/omarahmedZa/dsh-linux-launcher.git dsh-clone-check && cd dsh-clone-check && ./install.sh --prefix /tmp/dsh-clone-prefix && /tmp/dsh-clone-prefix/bin/dsh-launcher --status; ./install.sh --prefix /tmp/dsh-clone-prefix --uninstall`
Expected: clone succeeds; install + status + uninstall behave as expected.

- [ ] **Step 5: Report**

Include the repo URL, the exact menu name to search for, how to stop it, and where logs live.

# Dependency Bootstrap Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `install.sh` detect missing requirements and let the user install them user-locally or system-wide.

**Architecture:** A mode selector (`user`/`system`/`none`) runs before file installation. User mode bootstraps nvm and Node under `~/.nvm`; system mode installs the official Node tarball under a configurable prefix (default `/usr/local`); both install `dsh` with npm. Missing apt packages are installed in one `sudo apt-get install` call after confirmation. The launcher prefers the newest nvm Node.

**Tech Stack:** Bash, nvm, official Node tarballs, apt-get, sudo, shellcheck, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-07-dependency-bootstrap-design.md`

## Global Constraints

- Refuse to run as root; never modify `~/.dsh`.
- No `sudo` until the user selects a mode or passes `--yes`; `--deps=none` never runs sudo.
- Non-interactive runs default to user mode.
- System mode installs Node 26.13.1 only under `DSH_NODE_BASE` (default `/usr/local`).
- Existing `--prefix`, `--keep-legacy`, `--uninstall`, `--install-dsh` keep working.
- All existing tests keep passing; new tests pass `--no-deps` where dependency behavior is irrelevant.

## Review Focus

- `--deps=none` performs no network, npm, or sudo calls.
- The prompt is skipped (user mode chosen) when stdin is not a TTY.
- User mode reuses a supported nvm Node and does not reinstall it.
- System mode works on x86_64 and aarch64 and leaves the distro Node untouched.
- A newly installed Node causes `dsh` to be installed with that Node, even if an older `dsh` is on PATH.
- `sudo apt-get` is never invoked without `--yes` or an interactive yes.
- The launcher prefers Node 26 over Node 20 from nvm.

---

### Task 1: Flags, detection, and mode selection

**Files:**
- Modify: `install.sh`
- Test: `tests/install.test.sh`

**Interfaces:**
- `--deps=user|system|none`, `--no-deps`, `--yes`.
- Functions: `version_supported`, `node_bin_supported`, `node_supported_any`, `select_deps_mode`.

- [x] **Step 1: Add failing tests**

In `tests/install.test.sh`:
- `install_app` adds `--no-deps` by default.
- `t_no_deps_skips_network`: stubs `git` and `curl` to touch a marker, runs `--deps=none`, asserts marker absent and launcher installed.
- `t_noninteractive_defaults_user`: run without `--deps` and without a TTY, assert output contains `using user-local mode` (or equivalent) and a stub nvm is consulted.
- `t_invalid_deps_mode`: `--deps=bogus` exits 2.

- [x] **Step 2: Run to see failures**

Run: `bash tests/install.test.sh`
Expected: new cases FAIL.

- [x] **Step 3: Implement flags and detection**

Add `DEPS_MODE`, `ASSUME_YES`; parse `--deps=*`, `--deps <mode>`, `--no-deps`, `--yes`. Refactor version checking into `version_supported <version>` and `node_bin_supported <path>`. `select_deps_mode` prints the missing summary, prompts only when `[ -t 0 ] && [ -t 1 ]`, and otherwise selects `user`.

- [x] **Step 4: Run tests**

Run: `bash tests/install.test.sh`
Expected: new cases PASS.

- [x] **Step 5: Commit**

```bash
git add install.sh tests/install.test.sh
git commit -m "feat: add dependency mode selection to installer"
```

### Task 2: User-local Node and dsh bootstrap

**Files:**
- Modify: `install.sh`
- Test: `tests/install.test.sh`

**Interfaces:**
- `bootstrap_user_node` sets `NPM_BIN` and exports the Node bin dir.
- `install_dsh` uses `NPM_BIN`.
- `NODE_JUST_INSTALLED` forces a dsh install.

- [x] **Step 1: Add failing tests**

- `t_user_reuses_supported_nvm`: create fake `nvm.sh`, `versions/node/v26.13.1/bin/node`, and `npm`; no dsh; run `--deps=user`; assert npm received `install -g @deepseek-ai/dsh` and nvm install was not called.
- `t_user_installs_node_when_missing`: fake `nvm()` creates the Node tree on `install 26.13.1`; assert nvm install called and npm install ran.

- [x] **Step 2: Run to see failures**

Run: `bash tests/install.test.sh`
Expected: both FAIL.

- [x] **Step 3: Implement**

Source `$NVM_DIR/nvm.sh`; clone nvm with git if missing; reuse the highest supported nvm Node; otherwise `nvm install 26.13.1`; set `NPM_BIN`; install dsh unless it already resolves and Node was not newly installed.

- [x] **Step 4: Run tests and shellcheck**

Run: `bash tests/install.test.sh && shellcheck install.sh`
Expected: PASS, clean.

- [x] **Step 5: Commit**

```bash
git add install.sh tests/install.test.sh
git commit -m "feat: bootstrap Node and dsh user-locally"
```

### Task 3: System-wide Node and apt packages

**Files:**
- Modify: `install.sh`
- Test: `tests/install.test.sh`

**Interfaces:**
- `DSH_NODE_BASE` (default `/usr/local`).
- `install_system_packages`, `bootstrap_system_node`.

- [x] **Step 1: Add failing tests**

- `t_system_packages_confirmed`: stub `sudo` and `apt-get`; run `--deps=system --yes`; assert `apt-get install -y` called with missing package names.
- `t_system_packages_not_confirmed`: non-TTY without `--yes`; assert no sudo call and the command is printed.
- `t_system_node_uses_base`: stub `curl`, `tar`, `sudo`, `uname`; set `DSH_NODE_BASE` to a temp dir; run `--deps=system`; assert the tarball URL contains `linux-x64` and a supported fake Node is installed.

- [x] **Step 2: Run to see failures**

Run: `bash tests/install.test.sh`
Expected: new cases FAIL.

- [x] **Step 3: Implement**

Map commands to apt packages; build one package list; run after `--yes` or an interactive confirmation; otherwise print. Download, extract, and symlink Node into `DSH_NODE_BASE`; install dsh with that npm via `sudo`.

- [x] **Step 4: Run tests and shellcheck**

Run: `bash tests/install.test.sh && shellcheck install.sh`
Expected: PASS, clean.

- [x] **Step 5: Commit**

```bash
git add install.sh tests/install.test.sh
git commit -m "feat: support system-wide dependency installation"
```

### Task 4: Launcher prefers the newest nvm Node

**Files:**
- Modify: `bin/dsh-launcher`
- Test: `tests/launcher.test.sh`, `tests/helpers/fake-dsh`

- [x] **Step 1: Add failing test**

Create nvm Node 20 and 26 bins, both symlinked to `fake-dsh`; make `fake-dsh` append `$0` to `FAKE_DSH_PATH_LOG`; run the launcher and assert the path contains `v26.13.1`.

- [x] **Step 2: Run to see failure**

Run: `bash tests/launcher.test.sh`
Expected: new case FAIL (v20 chosen).

- [x] **Step 3: Implement**

Select `ls -1d "$NVM_DIR"/versions/node/*/bin/dsh | sort -V | tail -n1`, verify executable, export its bin directory.

- [x] **Step 4: Run tests**

Run: `bash tests/launcher.test.sh`
Expected: PASS.

- [x] **Step 5: Commit**

```bash
git add bin/dsh-launcher tests/launcher.test.sh tests/helpers/fake-dsh
git commit -m "fix: prefer the newest nvm Node"
```

### Task 5: README, real run, CI, push

**Files:**
- Modify: `README.md`

- [x] **Step 1: Document modes and flags**

Add the prompt, mode table, `--deps`, `--yes`, what user/system install, and the browser caveat.

- [x] **Step 2: Full local gate**

Run: `bash -n ... && shellcheck ... && bash tests/desktop.test.sh && bash tests/launcher.test.sh && bash tests/install.test.sh`
Expected: green.

- [x] **Step 3: Real run**

Run `./install.sh` on this machine; since Node/dsh exist, assert no network/sudo call (no `Backed up` changes, no prompt), then `gtk-launch dsh`, `--status`, `--stop`.

- [x] **Step 4: Commit and push**

```bash
git add README.md docs
git commit -m "docs: document dependency installation"
git push origin main
```

- [x] **Step 5: Verify CI**

Watch the new run to completion.

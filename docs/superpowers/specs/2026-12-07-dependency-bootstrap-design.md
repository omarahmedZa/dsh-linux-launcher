# Dependency Bootstrap — Design

**Date:** 2026-12-07
**Status:** Awaiting approval

## Intent

`install.sh` currently prints instructions when Node, `dsh`, or a system tool is
missing. Make it detect missing requirements and offer the user a choice between
a user-local install and a system-wide install, with non-interactive flags for
scripted runs.

## Modes

| Mode | Node | dsh | System tools | sudo |
| --- | --- | --- | --- | --- |
| `user` (recommended) | nvm under `~/.nvm`; bootstrap nvm via git if absent; install Node 26.13.1 | `npm install -g` with that Node | `apt-get install` only for missing commands | Only for the system-tool step |
| `system` | Official Node 26.13.1 tarball under `/usr/local/lib/nodejs`, symlinked into `/usr/local/bin` | `sudo npm install -g` | `apt-get install` | Yes |
| `none` | Not installed | Not installed | Not installed | No |

When requirements are missing and stdin is a terminal, the installer asks:

```
Missing requirements: Node 24.22.3+, dsh, notify-send
  1) User-local (recommended): Node via nvm, dsh via npm
  2) System-wide: Node in /usr/local, dsh via sudo
  3) Skip dependency installation
Choice [1]:
```

Non-interactive runs default to `user`; system-tool installation still requires
`--yes` (otherwise the exact `sudo apt-get` command is printed). `--deps=system`
and `--deps=none` select a mode explicitly, and `--deps=user` skips the prompt.

## Requirements and detection

- Commands: `curl`, `flock`, `setsid`, `xdg-open`, `git`, `xz`, `sudo` (system
  mode), `notify-send` (optional notification).
- Node: supported means 24.22.3+ in 24.x, or 26.13.1+.
- dsh: `command -v dsh` succeeds. If Node was just installed, install dsh with
  the new npm even if an older `dsh` exists on `PATH`.
- Browser: `$BROWSER`, `xdg-open`, or a known browser binary. Never installed
  automatically; warn with a suggested command if none is found.

## Packages

- `curl` → `curl`
- `flock`, `setsid` → `util-linux`
- `xdg-open` → `xdg-utils`
- `notify-send` → `libnotify-bin`
- `git` → `git`
- `xz` → `xz-utils`

One `sudo apt-get install -y <packages>` call. `apt-get update` is not run
implicitly; a failed install reports the exact command to run.

## Node and dsh installation

- **user:** source `$NVM_DIR/nvm.sh`; if nvm is absent, `git clone
  https://github.com/nvm-sh/nvm.git "$NVM_DIR"`. Reuse a supported nvm Node if
  present; otherwise `nvm install 26.13.1`. Use that bin directory for the rest
  of the script and for `npm install -g @deepseek-ai/dsh`.
- **system:** download
  `https://nodejs.org/dist/v26.13.1/node-v26.13.1-linux-<arch>.tar.xz`, extract
  with `sudo tar` into `/usr/local/lib/nodejs`, symlink `node`, `npm`, `npx`,
  `corepack` into `/usr/local/bin`, then `sudo /usr/local/bin/npm install -g
  @deepseek-ai/dsh`.
- Arch maps x86_64→x64, aarch64→arm64, armv7l→armv7l.

## Launcher change

The nvm fallback currently picks the first glob match. Change it to choose the
highest version with `sort -V`, so a newly installed Node 26 is preferred over
an older one.

## Flags

- `--deps=user|system|none`
- `--yes` — run `sudo apt-get` without asking (sudo may still prompt for a
  password)
- `--no-deps` — alias for `--deps=none`
- Existing `--install-dsh` forces a fresh dsh install after the mode step.

## Non-goals

- Installing a browser.
- Uninstalling or replacing the distro's system Node.
- Running anything as root before the root-refusal check.

## Verification

- Existing suites stay green with `--no-deps` passed by the test harness.
- New tests: mode prompt/flag selection, `--no-deps`, user-mode reuse of an
  existing nvm Node, user-mode dsh install, system-mode command construction
  with stubs, and the highest-version nvm launcher choice.
- Real run on this machine (all requirements already present) makes no network
  or sudo calls.
- CI, then push to `main`.

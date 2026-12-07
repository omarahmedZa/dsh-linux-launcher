# DSH Linux Launcher — Design

**Date:** 2026-12-07
**Status:** Awaiting approval

## Intent

Launch DeepSeek Harness (`dsh web`) from the Linux applications menu or search
with one click, without opening a terminal, and ship that setup as a
reproducible public repository with an installer.

The machine already has an ad-hoc version of this: `~/.local/bin/deepseek-harness`
plus a `deepseek-harness.desktop` entry that starts the server and opens the
tokenized URL in the default browser. This project turns that into a maintained,
installable repo.

## Why a browser launcher, not a native shell

The official DSH Desktop is Electron and is packaged only for macOS and Windows
(`mac-arm64`, `mac-x64`, `win-x64`). Linux has no upstream build. An Electron
wrapper was considered and rejected by the user in favour of the lighter browser
launcher; a WebKitGTK shell was also rejected (the required GIR namespace is not
installed here and the UI targets Chromium).

## Goals

- A menu/search entry named **DSH** that starts the local web UI and opens it.
- Reuse a running instance instead of starting a second server.
- A "Stop DSH" desktop action and an explicit `--stop` flag.
- Idempotent, unprivileged installer with `--uninstall`.
- Works when launched from a GUI session that never sourced the user's shell rc
  files (nvm-installed Node).
- Clear, actionable errors surfaced as desktop notifications and logs.

## Non-goals

- An app window, tray icon, or Electron/WebKit shell.
- Bundling Node.js or `dsh`; the launcher uses the user's existing install.
- Windows/macOS support, auto-updates, or a GUI installer.
- Any change to `dsh` itself or to `~/.dsh` data.

## Anti-goals (failure even if it "works")

- Requiring `sudo` or writing outside the user's home.
- Deleting or migrating existing sessions, credentials, or settings.
- Silently opening a wrong or stale URL, or reporting success when the server
  failed to start.
- Leaving the menu with two duplicate DSH entries.

## Constraints

- `dsh` requires Node 24.22.3+ (24.x) or 26.13.1+; this machine uses nvm.
- `dsh web` prints a tokenized localhost URL and keeps running; `--no-open`
  suppresses its own browser launch.
- The URL is only valid while the server lives; state must not outlive it.
- Desktop sessions do not load `~/.bashrc`, so `node`/`dsh` are often absent
  from `PATH`.
- XDG base directories; desktop entry must be absolute-path executable.

## Approaches considered

1. **Electron shell** — real window, tray, menus; ~120 MB installed; extra
   security surface. Rejected by user.
2. **WebKitGTK shell** — tiny native window; requires `gir1.2-webkit2-4.1`
   everywhere; UI untested outside Chromium. Rejected.
3. **Browser launcher packaged as a repo** — chosen. No extra runtime, starts
   in under a second, behaves like any browser-based app.

## Design

### Repository layout

```
dsh-linux-launcher/
├── bin/dsh-launcher            # the launcher script
├── desktop/dsh.desktop.in      # template with @EXEC@ substitution
├── icons/dsh.svg               # scalable icon
├── icons/dsh-512.png           # raster icon
├── install.sh                  # install / --uninstall
├── README.md
├── LICENSE                     # MIT
├── .github/workflows/ci.yml    # bash -n, shellcheck, desktop-file-validate
└── docs/superpowers/specs/     # this design
```

### Launcher (`bin/dsh-launcher`)

- `--stop`: terminate the running server process group and clear state.
- `--status`: print running/stopped, PID, and URL; exit 0/1.
- `--foreground`: run `dsh web --no-open` attached to the terminal (debugging).
- Default: under `flock`, reuse a live URL from state, otherwise start
  `setsid dsh web --no-open`, log to
  `${XDG_STATE_HOME:-~/.local/state}/dsh/web.log`, poll the log for the
  tokenized URL (up to 120 s), verify it answers, persist it `0600`, then
  `xdg-open` it.
- nvm resolution: source `nvm.sh` if present, then search
  `~/.nvm/versions/node/*/bin` for `dsh`.
- Notifications via `notify-send` when available; always log.
- State files: `web.pid`, `web.url`, `web.log`, `launch.lock` in the state dir.

### Installer (`install.sh`)

- Default prefix `~/.local`; `--prefix DIR` supported.
- Installs `dsh-launcher` to `$PREFIX/bin`, icon to
  `$PREFIX/share/icons/hicolor/{scalable,512x512}/apps`, and renders
  `dsh.desktop` into `$PREFIX/share/applications` with the absolute exec path.
- Refreshes `update-desktop-database` and `gtk-update-icon-cache` when present.
- Detects the legacy `deepseek-harness` launcher and `deepseek-harness.desktop`;
  after the new entry is installed, removes them (backing up to `*.bak-<date>`)
  so search shows one entry. Skipped with `--keep-legacy`.
- Checks Node and `dsh`; warns with the exact install command. `--install-dsh`
  runs `npm install -g @deepseek-ai/dsh`.
- `--uninstall` stops the server and removes only files this installer owns.
- No `sudo`; refuses to run as root.

### Naming and branding

Per DSH's brand guidelines, the project does not use the full trademark in its
name: repository `dsh-linux-launcher`, app name **DSH**, binary `dsh-launcher`.
The desktop entry mentions "DeepSeek Harness" only descriptively ("Unofficial
Linux launcher for DeepSeek Harness"). The icon is the upstream DeepSeek whale
from the MIT-licensed repository, attributed in the README.

### GitHub

- Account: `omarahmedZa` (already authenticated via `gh`).
- Repository: `dsh-linux-launcher`, **public**, MIT, default branch `main`.
- Push includes README, installer, launcher, assets, CI, and spec.
- No release assets in v1; users clone and run `./install.sh`.

## Verification

- `bash -n` and `shellcheck` clean; `desktop-file-validate` passes.
- Install into a throwaway `--prefix` and confirm the launcher, icon, and
  desktop file land correctly.
- `dsh-launcher --status` before/after start; URL answers with HTTP 200.
- `--stop` terminates the process group and leaves no stale state.
- `--uninstall` removes all owned files and preserves `~/.dsh`.
- Real install, then confirm the entry resolves via `gtk-launch dsh`.
- After push: `gh repo view` and a fresh `git clone` of the remote succeed.

## Left to the builder

Exact polling cadence, log wording, shellcheck disables (if any), and whether to
add a `--no-browser` flag for scripting. These do not change user-visible scope.

# DSH Linux Launcher

[![CI](https://github.com/omarahmedZa/dsh-linux-launcher/actions/workflows/ci.yml/badge.svg)](https://github.com/omarahmedZa/dsh-linux-launcher/actions/workflows/ci.yml)

An unofficial Linux launcher for [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)
(`dsh`). It starts the local web UI when needed and opens it in your browser,
so you can launch it from your applications menu or search instead of a
terminal.

The official DSH Desktop app is packaged only for macOS and Windows. This
project covers Linux with the smallest useful thing: the existing web UI, a
proper menu entry, and a clean lifecycle.

## Requirements

- Linux desktop with an XDG applications menu (GNOME, KDE, COSMIC, XFCE, …)
- Node.js **24.22.3+ in the 24.x series, or 26.13.1+** (the version DSH requires)
- `dsh` installed globally: `npm install -g @deepseek-ai/dsh`
- A browser (`xdg-open` is used by default)
- `bash`, `curl`, `flock`, and `setsid` (standard on desktop Linux)

The launcher finds Node installed through nvm even when the desktop session
never sourced your shell rc files.

## Install

```bash
git clone https://github.com/omarahmedZa/dsh-linux-launcher.git
cd dsh-linux-launcher
./install.sh
```

If `dsh` is not installed yet:

```bash
./install.sh --install-dsh
```

Then search for **DSH** in your apps menu, or run:

```bash
dsh-launcher
```

The first launch can take a few seconds while the server starts. Later launches
reuse the running server and open the existing URL immediately.

## Installer options

| Option | Meaning |
| --- | --- |
| `--prefix DIR` | Install under `DIR` instead of `~/.local` |
| `--install-dsh` | Run `npm install -g @deepseek-ai/dsh` after installing |
| `--keep-legacy` | Keep the old `deepseek-harness` launcher and menu entry |
| `--uninstall` | Stop the server and remove the files this installer owns |
| `--help` | Show usage |

The installer never uses `sudo`. When installing to the default `~/.local`
prefix, it replaces the older ad-hoc `deepseek-harness` launcher and menu entry
(after backing them up as `*.bak-<timestamp>`) so search shows a single entry.
A custom `--prefix` leaves the real menu untouched.

## Launcher options

| Option | Meaning |
| --- | --- |
| `dsh-launcher` | Start or reuse the server, then open it |
| `dsh-launcher --status` | Report whether it is running and print the URL |
| `dsh-launcher --stop` | Stop the server and clear its state |
| `dsh-launcher --foreground` | Run `dsh web --no-open` attached to the terminal |

The desktop entry also provides a **Stop DSH** action.

## How it works

- State lives in `${XDG_STATE_HOME:-~/.local/state}/dsh`:
  `web.pid`, `web.url`, `web.log`, and `launch.lock`.
- A `flock` covers the reuse/start decision, so a double-click never starts two
  servers.
- The launcher starts `setsid dsh web --no-open`, waits for the tokenized
  localhost URL in the log, verifies it answers, then opens it with
  `xdg-open`.
- `web.url` and `web.log` are created with mode `0600`; the URL contains an
  access token.
- The PID file records the process start time from `/proc`, so a stale PID
  reused by an unrelated process is never signalled.

## Troubleshooting

**`dsh-launcher` says dsh was not found.** Install it with
`npm install -g @deepseek-ai/dsh`. If Node comes from nvm, make sure the
version satisfies DSH's requirement; the launcher searches
`~/.nvm/versions/node/*/bin`.

**The server does not start.** Read
`~/.local/state/dsh/web.log`; the desktop notification and stderr point there.

**A launch seems stuck.** Clear stale state with `dsh-launcher --stop`, then try
again. Port conflicts appear in the same log.

**The browser does not open.** Set `BROWSER=/path/to/browser`, or use
`dsh-launcher --status` and open the printed URL manually.

## Uninstall

```bash
./install.sh --uninstall
```

This stops the server and removes the launcher, desktop entry, and icons. It
does not touch `~/.dsh`, so your sessions, credentials, and settings stay. If
you also want to delete that data, remove `~/.dsh` yourself after uninstalling.

## Branding and attribution

This is an unofficial community project. It is not affiliated with, endorsed
by, or supported by DeepSeek. "DeepSeek", "DeepSeek Harness", and the whale
logo belong to DeepSeek; the icon is taken from the MIT-licensed
[deepseek-harness](https://github.com/deepseek-ai/deepseek-harness)
repository and is used here only to identify the app being launched.

The name of this project uses the "DSH" abbreviation, per the upstream
[brand guidelines](https://github.com/deepseek-ai/deepseek-harness/blob/master/BRAND_GUIDELINES.md).

## License

MIT. See [LICENSE](LICENSE).

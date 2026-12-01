# OxidePM bar widget for Omarchy

Shows the state of your [OxidePM](https://github.com/oxidekit/oxidepm) apps in the Omarchy bar, for example `OX 4 up` or `OX 3 up 1 down`. The text turns red when an app is errored, unhealthy or in backoff (all counted as "down"), and is dimmed when OxidePM is missing or its daemon is not running. Click it for a popup with each app's state, restart count, memory, hold or wait reason and last exit.

This is a third-party add-on. It is not part of Omarchy and is not endorsed by it.

## What it does and does not do

- It only reads. Every few seconds it runs `oxidepm --version` and `oxidepm status --json` and nothing else.
- It never starts the daemon, never starts, stops or restarts an app, and has no button that changes anything. If the daemon is not running it says so and shows the command to start it as text you can copy.
- If OxidePM is not installed it shows the install line as text. It never runs it.
- It touches no files: no config is written and nothing is read except the output of the two commands above.

The one file that runs outside the shell is `bin/oxidepm-widget-status` (Python 3, standard library only, about 200 lines). Read it before you enable the plugin; Omarchy plugins are not sandboxed.

## What the readout means

| Readout | Meaning |
| --- | --- |
| `OX 4 up` | Four apps are running. |
| `OX 3 up 1 down` | One app is errored, unhealthy or in backoff (red). "down" covers all three. |
| `... 1 held` | One app has an active hold. |
| `OX none` | OxidePM is running with no apps registered. |
| `OX off` | The OxidePM daemon is not running. |
| `OX old` | OxidePM is older than 0.5. |
| `OX restart` | The running daemon is older than the installed `oxidepm`; restart it when convenient. |
| `OX n/a` | `oxidepm` was not found. |
| `OX ?` | `oxidepm status --json` failed or returned something unexpected; click for the message. |

Starting, building and waiting apps are listed in the popup but not in the bar text; stopped apps are shown in the popup only.

## Requirements

- Omarchy with the plugin system (`omarchy plugin add`).
- OxidePM 0.5.0 or newer (pre-releases such as `0.5.0-rc.3` count) on Linux. Older releases print a different `status --json` format and are reported as `OX old`.
- `python3` on `PATH`.

The helper looks for `oxidepm` on `PATH`, then in `~/.local/bin`, `~/.cargo/bin`, `/usr/local/bin` and `/usr/bin`.

Until 0.5.0 is the latest release, the install script needs the version named, for example:

```sh
curl -fsSL https://raw.githubusercontent.com/oxidekit/oxidepm/prod/scripts/install.sh | OXIDEPM_VERSION=0.5.0-rc.3 sh
```

## Install

```sh
omarchy plugin add <repo-url> --enable
```

`<repo-url>` is a placeholder until this repository is public.

The widget lands in the right section of the bar. Place or remove it later with the bar widget settings.

## Remove

```sh
omarchy plugin disable io.github.oxidekit.oxidepm
omarchy plugin remove io.github.oxidekit.oxidepm
```

## Settings

| Key | Default | Meaning |
| --- | --- | --- |
| `refreshIntervalSec` | 5 | Seconds between status reads (2 to 600). |

## Notes on AI agents

OxidePM can limit AI agents that declare themselves (run with `OXIDEPM_ACTOR=ai:<name>`, or pointed at its `agent.sock`), so a confused or over-eager agent stays in bounds. Same-user code that does not declare itself counts as you. This widget only shows status; it does not manage agents.

## Development

```sh
scripts/check.sh
```

runs the helper tests (fixture JSON and fake `oxidepm` binaries; set `TMPDIR` if `/tmp` is small), `omarchy-plugin-validate` on this folder and `qmllint` on `Panel.qml` (syntax only, since Quickshell types are not visible to it).

## License

Apache License 2.0, see `LICENSE`.

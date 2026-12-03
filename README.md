# OxidePM bar widget for Omarchy

Shows the state of your [OxidePM](https://github.com/oxidekit/oxidepm) apps in the Omarchy bar, for example `OX 4 up` or `OX 3 up 1 down`. The text turns red when an app is errored, unhealthy or in backoff (all counted as "down"), and is dimmed when OxidePM is missing or its daemon is not running. Click it for a popup with each app's state, restart count, memory, hold or wait reason and last exit.

This is a third-party add-on. It is not part of Omarchy and is not endorsed by it.

## Status and project actions

- Every few seconds the widget reads status with `oxidepm --version` and `oxidepm status --json`. If OxidePM is missing or the daemon is down, the panel shows a command you can copy to your terminal.
- **Preview** reads the Procfile and shows the proposed import without writing any project files. Only clicking **Import and start** after a preview writes `oxidepm.config.toml` next to the Procfile and starts the apps it defines.
- The widget never starts the daemon by itself. The confirmed `oxidepm start` can launch it.

The widget runs `bin/oxidepm-widget-status` for status and `bin/oxidepm-widget-import` for preview and confirmation. The import helper can run `oxidepm --version`, `oxidepm import procfile` (with `--stdout` for preview), and `oxidepm start`. Both helpers use Python 3 and its standard library. Omarchy plugins run without a sandbox, so read the helpers before you enable the plugin.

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

The helpers look for `oxidepm` on `PATH`, then in `~/.local/bin`, `~/.cargo/bin`, `/usr/local/bin` and `/usr/bin`.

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

## Start a project

1. Open the widget panel and enter the folder containing your `Procfile.dev` or `Procfile`.
2. Click **Preview** or press Enter in the folder field. Review the app names, ports, commands, and the path where the config will be written.
3. Click **Import and start** with the app count shown to confirm. The apps run with your permissions and OxidePM keeps them running after you close the terminal. If the folder already has an `oxidepm.config.toml`, the helper refuses the import.

To undo the import, run `oxidepm stop @project` using the tag shown in the panel, then delete `oxidepm.config.toml` from the project folder.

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

OxidePM can limit AI agents that declare themselves (run with `OXIDEPM_ACTOR=ai:<name>`, or pointed at its `agent.sock`), so a confused or over-eager agent stays in bounds. Same-user code that does not declare itself counts as you.

## Development

```sh
scripts/check.sh
```

runs the helper tests (fixture JSON and fake `oxidepm` binaries), panel source checks, `omarchy-plugin-validate` on this folder and `qmllint` on `Panel.qml` (syntax only, since Omarchy's imports are resolved by the shell).

## License

Apache License 2.0, see `LICENSE`.

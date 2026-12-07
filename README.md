# OxidePM bar widget for Omarchy

Shows the state of your [OxidePM](https://github.com/oxidekit/oxidepm) apps in the Omarchy bar, for example `OX 4 up` or `OX 3 up 1 down`, with per-app details, bounded logs, confirmed single-app controls, pending approval visibility, Procfile import, and optional local Sentinel alerts.

This is a third-party add-on. It is not part of Omarchy and is not endorsed by it.

## What you see in 40 seconds

Start with an empty bar readout (`OX none` or `OX off`), open the panel, point it at a folder with a `Procfile.dev` or `Procfile`, review the preview and consent card, and click **Import and start 3 apps**. The bar updates to `OX 3 up` and the popup lists each app's state, restart count, memory, hold or wait reason, and last exit. Click any app row to view its PID, CPU, bounded log tail, or confirmed Restart/Stop actions. If a worker crashes, the bar turns red (`OX 2 up 1 down` while in backoff) and returns to `OX 3 up` once OxidePM restarts it. See [demo/SHOTS.md](demo/SHOTS.md) for the self-contained demo project and recording steps.

## Install

First install OxidePM 0.5.0 or newer (Linux `x86_64` and `aarch64`, glibc):

```sh
curl -fsSL https://raw.githubusercontent.com/oxidekit/oxidepm/prod/scripts/install.sh | sh
```

Then install and enable the plugin:

```sh
omarchy plugin add https://github.com/oxidekit/oxidepm-omarchy.git --enable
```

The widget lands in the right section of the bar. Move or remove it later from the bar widget settings.

## What it reads and what it can change

The three Python scripts in `bin/` are the only files in this repository that execute outside `omarchy-shell` (plus `omarchy-notification-send` if you opt in to `desktopNotifications`):

- **Status polling (`bin/oxidepm-widget-status`):** runs `oxidepm --version`, `oxidepm status --json`, and (when `showApprovals` is enabled) `oxidepm approvals list --json` every few seconds (`refreshIntervalSec`, default 5 s). Read-only; never starts the daemon, never approves or denies requests, and writes no files.
- **Per-app logs and confirmed controls (`bin/oxidepm-widget-action`):**
  - Clicking **Logs** runs `oxidepm --version` and `oxidepm logs <app> --lines 30 --json` on demand (read-only).
  - Clicking **Restart**, **Start**, or **Stop** opens an inline confirmation strip naming the exact command (`oxidepm restart <app>` or `oxidepm stop <app>`). Only clicking **Confirm** executes that single-app command. Wildcards (`all`), tags (`@tag`), `delete`, and `kill` are refused.
- **Procfile preview and confirmed start (`bin/oxidepm-widget-import`):**
  - Clicking **Preview** runs `oxidepm --version` and `oxidepm import procfile --stdout <procfile>`. It writes nothing to disk.
  - Only clicking **Import and start N apps** after a preview runs `oxidepm import procfile <procfile>` (creating `oxidepm.config.toml` beside the Procfile, never overwriting an existing one) and `oxidepm start <config>`.
  - The widget never starts the daemon on its own; only the confirmed `oxidepm start` can launch it.
- **Optional local Sentinel feed (`watchSentinel`, default off):** reads `$OXIDEPM_HOME/adapters/state/sentinel/feed.json` locally through Quickshell's file watcher when enabled. No network calls and no API keys.
- **Optional desktop alerts (`desktopNotifications`, default off):** sends debounced notifications via `omarchy-notification-send` (60 s per-app cooldown, capped per poll) only on new transitions into `errored`, `backoff`, or `unhealthy`.

## What the readout means

| Readout | Meaning |
| --- | --- |
| `OX 4 up` | Four apps are running. |
| `OX 3 up 1 down` | One app is errored, unhealthy, or in backoff (urgent red). "down" covers all three. |
| `... 1 held` | One app has an active launch hold. |
| `... · 1 apr` | One pending approval request is waiting in OxidePM's terminal approval inbox. |
| `OX none` | OxidePM is running with no apps registered. |
| `OX off` | The OxidePM daemon is not running. |
| `OX old` | OxidePM is older than 0.5.0. |
| `OX restart` | The running daemon is older than the installed `oxidepm`; restart it when convenient. |
| `OX n/a` | `oxidepm` was not found. |
| `OX ?` | `oxidepm status --json` failed or returned unexpected output; click for details. |

On a 28 px vertical bar the label switches to a compact two-line form (`OX` over the up or down count, with full details in the tooltip). Starting, building, waiting, and stopped apps appear in the popup.

## Start a project

1. Open the widget panel and enter the path to a folder containing a `Procfile.dev` or `Procfile`.
2. Click **Preview** or press Enter. Review the app names, assigned ports, commands, and consent notice:
   > "Importing will write oxidepm.config.toml in `<dir>`. Starting will run these commands as you, with your permissions, and OxidePM will keep them running after you close the terminal. If the OxidePM daemon is not running, starting launches it."
3. Click **Import and start N apps** to confirm. If `oxidepm.config.toml` already exists in that folder, the helper refuses the import.

To undo an import, run `oxidepm stop @<tag>` using the tag shown in the panel, then remove `oxidepm.config.toml` from the project folder.

## Requirements

- Omarchy with the plugin system (`omarchy plugin add`).
- OxidePM 0.5.0 or newer on Linux (`x86_64` and `aarch64`, glibc). Older releases use a different `status --json` format and display as `OX old`.
- `python3` 3.11 or newer on `PATH`.

The helpers search `PATH`, then `~/.local/bin`, `~/.cargo/bin`, `/usr/local/bin`, and `/usr/bin`.

## Agents

OxidePM keeps a confused or over-eager agent in bounds when the agent is run with `OXIDEPM_ACTOR=ai:<name>` or pointed at `agent.sock`. Same-user code that does not declare itself counts as you. Pending approval requests shown in the popup always link copyable terminal commands; approvals are never decided from the GUI.

## Security note

Omarchy plugins run inside the long-lived `omarchy-shell` process without a sandbox, and helpers run with your user permissions. Read `bin/oxidepm-widget-status`, `bin/oxidepm-widget-action`, and `bin/oxidepm-widget-import` before enabling this plugin: they are 806 lines of Python in total using only the standard library, with no network access and no shell interpolation. All dynamic text in `Panel.qml` renders as `PlainText`, and text handed to tooltips or desktop notifications neutralizes angle brackets and strips control characters.

## Updating and removing

Update:

```sh
omarchy plugin update io.github.oxidekit.oxidepm
```

Remove:

```sh
omarchy plugin disable io.github.oxidekit.oxidepm
omarchy plugin remove io.github.oxidekit.oxidepm
```

## Settings

| Key | Default | Meaning |
| --- | --- | --- |
| `refreshIntervalSec` | 5 | Seconds between status reads (2 to 600). |
| `showApprovals` | `true` | Query pending approvals (`oxidepm approvals list --json`) and show terminal handoff commands. |
| `watchSentinel` | `false` | Watch `$OXIDEPM_HOME/adapters/state/sentinel/feed.json` locally for open Sentinel items. |
| `desktopNotifications` | `false` | Send debounced `omarchy-notification-send` alerts on new app crash/backoff/unhealthy transitions. |

## Development

```sh
scripts/check.sh
```

Runs the helper, panel, and pre-listing unit tests, the offline demo kit test (`demo/test_demo.sh`), `omarchy-plugin-validate`, `qmllint` syntax checking on `Panel.qml`, and structural pre-listing checks (`scripts/prelist-check.sh`).

## License

Apache License 2.0, see [LICENSE](LICENSE).

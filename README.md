# OxidePM bar widget for Omarchy

Shows the state of your [OxidePM](https://github.com/oxidekit/oxidepm) apps in the Omarchy bar, for example `OX 4 up` or `OX 3 up 1 down`, with a Procfile preview and confirmation before importing and starting apps.

This is a third-party add-on. It is not part of Omarchy and is not endorsed by it.

## What you see in 40 seconds

Start with an empty bar readout (`OX none` or `OX off`), open the panel, point it at a folder with a `Procfile.dev` or `Procfile`, review the preview and consent card, and click **Import and start 3 apps**. The bar updates to `OX 3 up` and the popup lists each app's state, restart count, memory, hold or wait reason, and last exit. If a worker crashes, the bar turns red (`OX 2 up 1 down` while in backoff) and returns to `OX 3 up` once OxidePM restarts it. See [demo/SHOTS.md](demo/SHOTS.md) for the self-contained demo project and recording steps.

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

The two Python scripts in `bin/` are the only files in this repository that execute outside `omarchy-shell`:

- **Status polling (`bin/oxidepm-widget-status`):** runs `oxidepm --version` and `oxidepm status --json` every few seconds (`refreshIntervalSec`, default 5 s). Read-only; never starts the daemon and never modifies any file.
- **Procfile preview and confirmed start (`bin/oxidepm-widget-import`):**
  - Clicking **Preview** runs `oxidepm --version` and `oxidepm import procfile --stdout <procfile>`. It writes nothing to disk.
  - Only clicking **Import and start N apps** after a preview runs `oxidepm import procfile <procfile>` (creating `oxidepm.config.toml` beside the Procfile, never overwriting an existing one) and `oxidepm start <config>`.
  - The widget never starts the daemon on its own; only the confirmed `oxidepm start` can launch it.

## What the readout means

| Readout | Meaning |
| --- | --- |
| `OX 4 up` | Four apps are running. |
| `OX 3 up 1 down` | One app is errored, unhealthy, or in backoff (urgent red). "down" covers all three. |
| `... 1 held` | One app has an active launch hold. |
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

OxidePM keeps a confused or over-eager agent in bounds when the agent is run with `OXIDEPM_ACTOR=ai:<name>` or pointed at `agent.sock`. Same-user code that does not declare itself counts as you.

## Security note

Omarchy plugins run inside the long-lived `omarchy-shell` process without a sandbox, and helpers run with your user permissions. Read `bin/oxidepm-widget-status` and `bin/oxidepm-widget-import` before enabling this plugin: they are 496 lines of Python in total using only the standard library, with no network access and no shell interpolation. All dynamic text in `Panel.qml` renders as `PlainText` and tooltip text neutralizes angle brackets.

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

## Development

```sh
scripts/check.sh
```

Runs the helper and panel unit tests, the offline demo kit test (`demo/test_demo.sh`), `omarchy-plugin-validate`, `qmllint` syntax checking on `Panel.qml`, and structural pre-listing checks (`scripts/prelist-check.sh`).

## License

Apache License 2.0, see [LICENSE](LICENSE).

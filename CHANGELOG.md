# Changelog

All notable changes to this plugin are documented in this file.

## 0.3.0

- Add expandable per-app detail drawers showing PID, CPU, process count, last output age, health failures, and hold expiry.
- Add on-demand bounded log tails (`oxidepm logs <app> --lines 30 --json`, scrubbed and plain-text rendered) and confirmed single-app `Restart` / `Start` / `Stop` actions via `bin/oxidepm-widget-action`.
- Add read-only pending approval counts and popup details (`oxidepm approvals list --json`) with copyable terminal commands (`show` and `approve`), preserving interactive TTY approval rules.
- Add opt-in local Sentinel `feed.json` watching via `Commons.WatchedFile` (`watchSentinel`, default off) and opt-in debounced desktop crash notifications via `omarchy-notification-send` (`desktopNotifications`, default off).

## 0.2.1

- Align bar and popup styling with Omarchy 4.6 theme surfaces (`barForeground` on the bar and `popups.text` in the panel).
- Use Omarchy's native `WidgetButton` rendering and add a compact two-line readout for 28 px vertical bars.
- Load popup panel content lazily through `KeyboardPanel.content`.
- Add `i18n/en.json` translation catalog with `Commons.Translations` and locale-aware number formatting.
- Neutralize markup characters before passing dynamic text to the bar tooltip and add markup-safety regression tests.
- Isolate missing-binary helper tests from any system-installed `oxidepm`.
- Add the self-contained Procfile demo kit under `demo/` and pre-listing structural checks in `scripts/prelist-check.sh`.

## 0.2.0

- Add confirmed Procfile preview and import-and-start flow in the popup panel (`bin/oxidepm-widget-import`).
- License the plugin under the Apache License 2.0.
- Use the latest stable OxidePM installer command in the panel and README.

## 0.1.0

- Initial read-only OxidePM bar widget polling `oxidepm --version` and `oxidepm status --json` (`bin/oxidepm-widget-status`).
- Popup listing per-app state, restarts, memory, hold or wait reasons, and last exit.

import json
import re
import unittest
from pathlib import Path


class PanelStaticTests(unittest.TestCase):
    root = Path(__file__).resolve().parents[1]
    panel = (root / "Panel.qml").read_text(encoding="utf-8")
    manifest = json.loads((root / "manifest.json").read_text(encoding="utf-8"))
    en_catalog = json.loads((root / "i18n" / "en.json").read_text(encoding="utf-8"))
    commands = re.findall(r"\b(proc|importProc|actionProc)\.command\s*=\s*([^\n]+)", panel)

    def test_panel_avoids_rich_text(self):
        # Helper output, logs, approvals, and Procfile content must never be interpreted as markup.
        for mode in ("Text.RichText", "TextEdit.RichText", "StyledText", "Text.AutoText", "TextEdit.AutoText"):
            self.assertNotIn(mode, self.panel)

    def test_every_text_and_text_edit_forces_plain_text(self):
        # QML Text defaults to AutoText, so every owned Text and TextEdit must set PlainText explicitly.
        for kind, expected in (("Text", "textFormat: Text.PlainText"), ("TextEdit", "textFormat: TextEdit.PlainText")):
            blocks = re.findall(rf"(?<![A-Za-z0-9_]){kind}\s*\{{", self.panel)
            self.assertGreater(len(blocks), 0, f"expected at least one {kind} block")
            for match in re.finditer(rf"(?<![A-Za-z0-9_]){kind}\s*\{{", self.panel):
                snippet = self.panel[match.start(): match.start() + 300]
                self.assertIn(expected, snippet, f"{kind} at offset {match.start()} missing {expected}")

    def test_tooltip_and_notifications_neutralize_markup(self):
        # Dynamic text handed to shell-owned sinks must neutralize angle brackets first.
        self.assertIn("tooltipText: root.neutral(root.tooltip)", self.panel)
        self.assertRegex(self.panel, r"function\s+neutral\s*\([^)]*\)\s*\{[^}]*replace\(/</g")
        self.assertRegex(self.panel, r"function\s+neutral\s*\([^)]*\)\s*\{[^}]*replace\(/>/g")
        self.assertIn('Quickshell.execDetached(["omarchy-notification-send", "--app-name", "OxidePM", "-u", "critical", headline, body])', self.panel)
        self.assertIn("root.neutral(root.stripControl(app.name", self.panel)

    def test_helper_commands_start_with_python_without_shell(self):
        # Every Process command passes arguments directly to Python, with no shell wrapper.
        procs = {p for p, _ in self.commands}
        self.assertEqual(procs, {"proc", "importProc", "actionProc"})
        for process, rhs in self.commands:
            for bracket in re.findall(r"\[([^\]]*)\]", rhs):
                self.assertRegex(bracket, r'^\s*"python3"\s*,', process)

    def test_import_modes_and_arguments_are_explicit(self):
        import_cmds = re.findall(r"\bimportProc\.command\s*=\s*\[([^\]]*)\]", self.panel)
        parsed = [tuple(s.strip() for s in argv.split(",")) for argv in import_cmds]
        self.assertCountEqual(parsed, [
            ('"python3"', 'root.importHelper', '"preview"', 'root.folderText'),
            ('"python3"', 'root.importHelper', '"apply"', 'root.preview.dir',
             '"--fingerprint"', 'root.preview.fingerprint'),
        ])

    def test_action_controls_require_confirmation_and_never_bypass_tty_approvals(self):
        # App lifecycle buttons open inline confirmation; only confirmActionButton invokes runConfirmedAction.
        self.assertEqual(self.panel.count("root.runConfirmedAction()"), 1)
        self.assertRegex(
            self.panel,
            r"Button\s*\{\s*id:\s*confirmActionButton\b[^{}]*focusable:\s*false[^{}]*onClicked:\s*root\.runConfirmedAction\(\)",
        )
        self.assertNotIn("approvals approve", self.panel)
        self.assertNotIn("approvals deny", self.panel)
        self.assertNotIn("QtWebSockets", self.panel)

    def test_sentinel_and_notifications_are_opt_in_and_bounded(self):
        defaults = self.manifest["barWidget"]["defaults"]
        self.assertIs(defaults["watchSentinel"], False)
        self.assertIs(defaults["desktopNotifications"], False)
        self.assertIs(defaults["showApprovals"], True)
        self.assertIn("Commons.WatchedFile", self.panel)
        self.assertIn('path: root.watchSentinelEnabled && root.bar !== null ? root.sentinelFeedPath : ""', self.panel)
        self.assertIn("notifyCooldownMs", self.panel)
        self.assertIn("notifyBatchMax", self.panel)

    def test_panel_does_not_open_urls(self):
        self.assertNotIn("Qt.openUrlExternally", self.panel)

    def test_apply_button_names_the_app_count(self):
        self.assertRegex(
            self.panel,
            r'Button\s*\{\s*id:\s*applyButton\b[^{}]*'
            r'text:\s*strings\.tn\("import\.apply",\s*root\.previewApps\.length\)\.arg\(root\.num\(root\.previewApps\.length\)\)',
        )
        apply_entry = self.en_catalog.get("import.apply")
        self.assertIsInstance(apply_entry, dict)
        self.assertIn("Import and start %1 app", apply_entry.get("one", ""))
        self.assertIn("Import and start %1 apps", apply_entry.get("other", ""))

    def test_i18n_keys_exist_in_english_catalog(self):
        keys = set(re.findall(r'strings\.tn?\(\s*"([A-Za-z0-9._-]+)"\s*[,)]', self.panel))
        self.assertGreater(len(keys), 25)
        for key in sorted(keys):
            self.assertIn(key, self.en_catalog, f"missing key in i18n/en.json: {key}")
        for prefix in ("bar.", "compact."):
            for suffix in ("missing", "old", "restart", "off", "error", "pending", "none"):
                self.assertIn(prefix + suffix, self.en_catalog)
        for state in ("waiting", "building", "starting", "running", "unhealthy",
                      "backoff", "stopping", "stopped", "errored", "unknown"):
            self.assertIn("appState." + state, self.en_catalog)

    def test_omarchy_46_surface_and_lazy_panel_conventions(self):
        self.assertIn("foreground: root.barForeground", self.panel)
        self.assertIn("Commons.Color.popups.text", self.panel)
        self.assertNotIn("labelVisible: false", self.panel)
        self.assertIn("content: PanelKeyCatcher", self.panel)
        self.assertIn("Commons.Translations", self.panel)
        self.assertIn("Commons.I18n.formatNumber", self.panel)

    def test_install_line_uses_stable_installer(self):
        expected = "curl -fsSL https://raw.githubusercontent.com/oxidekit/oxidepm/prod/scripts/install.sh | sh"
        readme = (self.root / "README.md").read_text(encoding="utf-8")
        self.assertIn(f'readonly property string installLine: "{expected}"', self.panel)
        self.assertNotIn("OXIDEPM_VERSION=", self.panel)
        self.assertIn(expected, readme)
        self.assertNotIn("OXIDEPM_VERSION=", readme)
        self.assertNotRegex(readme, r"0\.5\.0-rc\.\d+")

import re
import unittest
from pathlib import Path


class PanelStaticTests(unittest.TestCase):
    panel = (Path(__file__).resolve().parents[1] / "Panel.qml").read_text(encoding="utf-8")
    commands = re.findall(r"\b(proc|importProc)\.command\s*=\s*\[([^\]]*)\]", panel)

    def test_panel_avoids_rich_text(self):
        # Helper output and Procfile content must never be interpreted as markup.
        for mode in ("Text.RichText", "TextEdit.RichText", "StyledText"):
            self.assertNotIn(mode, self.panel)

    def test_helper_commands_start_with_python(self):
        # Both processes pass arguments directly to Python, with no shell wrapper.
        self.assertEqual({process for process, _ in self.commands}, {"proc", "importProc"})
        for process, argv in self.commands:
            self.assertRegex(argv, r'^\s*"python3"\s*,', process)

    def test_import_modes_and_arguments_are_explicit(self):
        # Only the explicit preview and apply paths can build import arguments.
        commands = [tuple(s.strip() for s in argv.split(","))
                    for process, argv in self.commands if process == "importProc"]
        self.assertCountEqual(commands, [
            ('"python3"', 'root.importHelper', '"preview"', 'folderField.text'),
            ('"python3"', 'root.importHelper', '"apply"', 'root.preview.dir',
             '"--fingerprint"', 'root.preview.fingerprint'),
        ])

    def test_panel_does_not_open_urls(self):
        # Displayed project text must never launch an external handler.
        self.assertNotIn("Qt.openUrlExternally", self.panel)

    def test_apply_button_names_the_app_count(self):
        # The confirmation label must tell the user how many apps they are starting.
        self.assertRegex(self.panel, r'Button\s*\{\s*id:\s*applyButton\b[^{}]*'
                         r'text:\s*"Import and start "\s*\+\s*root\.previewApps\.length\b')

    def test_install_line_uses_stable_installer(self):
        # The copyable install command targets the latest stable release without pinning an RC.
        expected = "curl -fsSL https://raw.githubusercontent.com/oxidekit/oxidepm/prod/scripts/install.sh | sh"
        readme = (Path(__file__).resolve().parents[1] / "README.md").read_text(encoding="utf-8")
        self.assertIn(f'readonly property string installLine: "{expected}"', self.panel)
        self.assertNotIn("OXIDEPM_VERSION=", self.panel)
        self.assertIn(expected, readme)
        self.assertNotIn("OXIDEPM_VERSION=", readme)
        self.assertNotRegex(readme, r"0\.5\.0-rc\.\d+")

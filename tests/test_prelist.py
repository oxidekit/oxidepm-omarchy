import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts" / "prelist-check.sh"
TMP_BASE = os.environ.get("TMPDIR") or tempfile.gettempdir()


class PrelistCheckTests(unittest.TestCase):
    def setUp(self):
        self.work = Path(tempfile.mkdtemp(prefix="prelist-test-", dir=TMP_BASE))

    def tearDown(self):
        shutil.rmtree(self.work, ignore_errors=True)

    def make_repo(self):
        repo = self.work / "repo"
        repo.mkdir()
        (repo / "bin").mkdir()
        (repo / "manifest.json").write_text(json.dumps({
            "schemaVersion": 1,
            "id": "io.github.example.sample",
            "name": "Sample",
            "version": "0.2.1",
            "author": "Example",
            "license": "Apache-2.0",
            "kinds": ["bar-widget"],
            "entryPoints": {"barWidget": "Panel.qml"},
            "barWidget": {"defaultSection": "right"},
        }), encoding="utf-8")
        (repo / "Panel.qml").write_text("import QtQuick\nItem {}\n", encoding="utf-8")
        (repo / "LICENSE").write_text("Apache License 2.0\n", encoding="utf-8")
        (repo / "CHANGELOG.md").write_text("# Changelog\n\n## 0.2.1\n\n- Initial.\n", encoding="utf-8")
        (repo / "README.md").write_text("# Sample\n\nSee [LICENSE](LICENSE).\n", encoding="utf-8")
        helper = repo / "bin" / "helper"
        helper.write_text("#!/usr/bin/env python3\nprint('ok')\n", encoding="utf-8")
        helper.chmod(0o755)
        self.git(repo, "init", "-q")
        self.git(repo, "config", "user.name", "Test User")
        self.git(repo, "config", "user.email", "test@example.com")
        self.git(repo, "add", ".")
        self.git(repo, "commit", "-q", "-m", "Initial commit")
        return repo

    def git(self, repo, *args):
        subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True, text=True)

    def run_check(self, repo, *extra):
        return subprocess.run(
            [str(SCRIPT), *extra, str(repo)],
            capture_output=True,
            text=True,
            timeout=30,
        )

    def test_clean_repo_passes(self):
        repo = self.make_repo()
        proc = self.run_check(repo)
        self.assertEqual(proc.returncode, 0, proc.stderr + proc.stdout)
        self.assertIn("PRELIST OK", proc.stdout)

    def test_placeholder_fails(self):
        repo = self.make_repo()
        (repo / "README.md").write_text("# Sample\n\nomarchy plugin add <repo-url>\n", encoding="utf-8")
        self.git(repo, "commit", "-q", "-am", "Add placeholder")
        proc = self.run_check(repo)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("<repo-url>", proc.stderr)

    def test_symlink_fails(self):
        repo = self.make_repo()
        os.symlink("LICENSE", repo / "link.txt")
        self.git(repo, "add", "link.txt")
        self.git(repo, "commit", "-q", "-m", "Add symlink")
        proc = self.run_check(repo)
        self.assertEqual(proc.returncode, 1)

    def test_version_mismatch_fails(self):
        repo = self.make_repo()
        (repo / "CHANGELOG.md").write_text("# Changelog\n\n## 0.1.0\n\n- Old.\n", encoding="utf-8")
        self.git(repo, "commit", "-q", "-am", "Mismatch version")
        proc = self.run_check(repo)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("does not match top CHANGELOG version", proc.stderr)

    def test_missing_linked_file_fails(self):
        repo = self.make_repo()
        (repo / "README.md").write_text("# Sample\n\n![Preview](preview.png)\n", encoding="utf-8")
        self.git(repo, "commit", "-q", "-am", "Link missing preview")
        proc = self.run_check(repo)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("missing path", proc.stderr)

    def test_wrong_license_fails(self):
        repo = self.make_repo()
        manifest = json.loads((repo / "manifest.json").read_text(encoding="utf-8"))
        manifest["license"] = "MIT"
        (repo / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
        self.git(repo, "commit", "-q", "-am", "Change license")
        proc = self.run_check(repo)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("Apache-2.0", proc.stderr)

    def test_dirty_tree_fails(self):
        repo = self.make_repo()
        (repo / "untracked.txt").write_text("hi\n", encoding="utf-8")
        proc = self.run_check(repo)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("not clean", proc.stderr)

    def test_final_requires_exact_tag(self):
        repo = self.make_repo()
        proc = self.run_check(repo, "--final")
        self.assertEqual(proc.returncode, 1)
        self.assertIn("exact git tag", proc.stderr)
        self.git(repo, "tag", "v0.2.1")
        proc_tagged = self.run_check(repo, "--final")
        self.assertEqual(proc_tagged.returncode, 0, proc_tagged.stderr + proc_tagged.stdout)


if __name__ == "__main__":
    unittest.main()

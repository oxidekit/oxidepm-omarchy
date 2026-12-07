import importlib.machinery
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HELPER = os.path.join(ROOT, "bin", "oxidepm-widget-action")
TMP_BASE = os.environ.get("TMPDIR") or tempfile.gettempdir()

FAKE = r'''#!{python}
import json, os, sys
cfg = json.load(open({cfg!r}))
rec = {{"argv": sys.argv[1:], "env": dict(os.environ)}}
with open(cfg["log"], "a") as f:
    f.write(json.dumps(rec) + "\n")
a = sys.argv[1:]
if a == ["--version"]:
    print(cfg["version"]); sys.exit(0)
if a[:1] == ["logs"]:
    if cfg.get("logs_code"):
        sys.stderr.write(cfg.get("logs_err", "logs failed") + "\n"); sys.exit(cfg["logs_code"])
    if cfg.get("logs_raw") is not None:
        sys.stdout.write(cfg["logs_raw"]); sys.exit(0)
    sys.stdout.write(json.dumps(cfg.get("logs", []))); sys.exit(0)
if a[:1] in (["restart"], ["stop"]):
    if cfg.get("ctrl_code"):
        sys.stderr.write(cfg.get("ctrl_err", "refused") + "\n"); sys.exit(cfg["ctrl_code"])
    sys.stdout.write("ok\n"); sys.exit(0)
sys.stderr.write("unexpected call\n"); sys.exit(64)
'''


def load_module():
    loader = importlib.machinery.SourceFileLoader("widget_action", HELPER)
    spec = importlib.util.spec_from_loader("widget_action", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class ActionBase(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="widget-action-", dir=TMP_BASE)
        self.bindir = os.path.join(self.dir, "bin")
        self.home = os.path.join(self.dir, "home")
        os.makedirs(self.bindir)
        os.makedirs(self.home)
        self.log = os.path.join(self.dir, "calls.jsonl")
        self.cfg = {}
        self.install()

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def install(self, **over):
        self.cfg.update(log=self.log, version="oxidepm 0.5.0", logs=["hello", "world"])
        self.cfg.update(over)
        cfg_path = os.path.join(self.dir, "fake.json")
        with open(cfg_path, "w") as f:
            json.dump(self.cfg, f)
        path = os.path.join(self.bindir, "oxidepm")
        with open(path, "w") as f:
            f.write(FAKE.format(python=sys.executable, cfg=cfg_path))
        os.chmod(path, 0o755)

    def calls(self):
        if not os.path.exists(self.log):
            return []
        with open(self.log) as f:
            return [json.loads(line) for line in f]

    def run_helper(self, *args, extra_env=None, path=None):
        env = {"PATH": self.bindir if path is None else path, "HOME": self.home}
        env.update(extra_env or {})
        proc = subprocess.run([sys.executable, HELPER, *args], env=env, capture_output=True, text=True, timeout=30)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(proc.stdout.count("\n"), 1)
        return json.loads(proc.stdout)


class ActionLogsTests(ActionBase):
    def test_logs_reads_and_scrubs_ansi_bidi_and_preserves_markup_text(self):
        self.install(logs=[
            "\x1b[32mINFO\x1b[0m started\u202eevil",
            '  <img src="https://example.invalid/x"><b>line</b>',
            "x" * 500,
        ])
        out = self.run_helper("logs", "demo-web", "--lines", "30")
        self.assertEqual(out["state"], "ok")
        self.assertEqual(out["action"], "logs")
        self.assertEqual(out["app"], "demo-web")
        self.assertEqual(out["lines"][0], "INFO startedevil")
        self.assertEqual(out["lines"][1], '  <img src="https://example.invalid/x"><b>line</b>')
        self.assertEqual(len(out["lines"][2]), 300)
        self.assertEqual([c["argv"] for c in self.calls()], [
            ["--version"],
            ["logs", "demo-web", "--lines", "30", "--json"],
        ])

    def test_logs_rejects_out_of_range_lines(self):
        for bad in ("0", "-1", "101", "abc"):
            out = self.run_helper("logs", "web", "--lines", bad)
            self.assertEqual(out["state"], "refused")
        self.assertEqual(self.calls(), [])

    def test_logs_handles_invalid_json(self):
        self.install(logs_raw="{not-json")
        out = self.run_helper("logs", "web")
        self.assertEqual(out["state"], "error")
        self.assertEqual(out["lines"], [])


class ActionControlTests(ActionBase):
    def test_restart_and_stop_run_single_app_with_filtered_env(self):
        extra = {
            "OXIDEPM_ACTOR": "ai:sneaky",
            "OXIDEPM_SOCKET": "/tmp/fake.sock",
            "SECRET_TOKEN": "s3cret",
            "OXIDEPM_HOME": os.path.join(self.dir, "ohome"),
        }
        r = self.run_helper("restart", "shop-worker", extra_env=extra)
        self.assertEqual(r["state"], "ok")
        self.assertEqual(r["message"], "Restarted shop-worker")
        s = self.run_helper("stop", "shop-worker", extra_env=extra)
        self.assertEqual(s["state"], "ok")
        self.assertEqual(s["message"], "Stopped shop-worker")
        calls = self.calls()
        self.assertEqual([c["argv"] for c in calls], [
            ["--version"], ["restart", "shop-worker"],
            ["--version"], ["stop", "shop-worker"],
        ])
        for c in calls:
            self.assertNotIn("OXIDEPM_ACTOR", c["env"])
            self.assertNotIn("OXIDEPM_SOCKET", c["env"])
            self.assertNotIn("SECRET_TOKEN", c["env"])
            self.assertEqual(c["env"]["OXIDEPM_HOME"], extra["OXIDEPM_HOME"])

    def test_daemon_refusal_is_surfaced_cleanly(self):
        self.install(ctrl_code=1, ctrl_err="E_PROTECTED: \x1b[31mapp is protected\x1b[0m\nsecond")
        out = self.run_helper("stop", "prod-db")
        self.assertEqual(out["state"], "refused")
        self.assertEqual(out["message"], "E_PROTECTED: app is protected")
        self.assertNotIn("\x1b", out["message"])

    def test_refuses_wildcard_tag_flag_and_unsupported_actions(self):
        for argv in (
            ("restart", "all"),
            ("stop", "ALL"),
            ("restart", "@proj"),
            ("stop", "--force"),
            ("logs", "bad name"),
            ("delete", "web"),
            ("kill", "web"),
            ("approve", "apr_123"),
            ("restart",),
        ):
            out = self.run_helper(*argv)
            self.assertEqual(out["state"], "refused", argv)
        self.assertEqual(self.calls(), [])

    def test_missing_binary_isolated_from_host(self):
        mod = load_module()
        mod.SEARCH_DIRS = ()
        saved = os.environ.get("PATH")
        os.environ["PATH"] = os.path.join(self.dir, "empty")
        try:
            out = mod.handle(["restart", "web"])
        finally:
            if saved is None:
                del os.environ["PATH"]
            else:
                os.environ["PATH"] = saved
        self.assertEqual(out["state"], "refused")
        self.assertEqual(out["message"], "oxidepm was not found")

    def test_old_version_refused(self):
        self.install(version="oxidepm 0.4.9")
        out = self.run_helper("restart", "web")
        self.assertEqual(out["state"], "refused")
        self.assertEqual([c["argv"] for c in self.calls()], [["--version"]])


if __name__ == "__main__":
    unittest.main()

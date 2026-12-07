import hashlib
import importlib.machinery
import importlib.util
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HELPER = os.path.join(ROOT, "bin", "oxidepm-widget-import")
TMP_BASE = os.environ.get("TMPDIR") or tempfile.gettempdir()

TOML = """\
[[apps]]
name = "proj-{n}"
mode = "cmd"
binary = "/bin/sh"
args = [
    "-c",
    {cmd},
]
cwd = "{dir}"
tags = ["proj"]
port = {port}
kill_timeout = 10000

[apps.env]
PORT = "{port}"
"""

FAKE = r'''#!{python}
import json, os, sys, time
cfg = json.load(open({cfg!r}))
rec = {{"argv": sys.argv[1:], "env": dict(os.environ), "cwd": os.getcwd()}}
with open(cfg["log"], "a") as f:
    f.write(json.dumps(rec) + "\n")
a = sys.argv[1:]
if a == ["--version"]:
    print(cfg["version"]); sys.exit(0)
if a[:2] == ["import", "procfile"]:
    if cfg.get("garbage"):
        sys.stdout.write("\x00not toml at all {{{{\n"); sys.exit(0)
    if cfg.get("import_code"):
        sys.stderr.write(cfg["import_err"] + "\nsecond line\n"); sys.exit(cfg["import_code"])
    if a[2] == "--stdout":
        sys.stdout.write(cfg["toml"]); sys.exit(0)
    open(os.path.join(os.path.dirname(a[2]), "oxidepm.config.toml"), "w").write(cfg["toml"])
    sys.exit(0)
if a[:1] == ["start"]:
    if cfg.get("start_sleep"):
        time.sleep(cfg["start_sleep"])
    if cfg.get("start_code"):
        sys.stderr.write("boom\n"); sys.exit(cfg["start_code"])
    sys.exit(0)
sys.stderr.write("unexpected call\n"); sys.exit(64)
'''


def load_module():
    loader = importlib.machinery.SourceFileLoader("widget_import", HELPER)
    spec = importlib.util.spec_from_loader("widget_import", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class Base(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="widget-import-", dir=TMP_BASE)
        os.chmod(self.dir, 0o700)
        self.bindir = os.path.join(self.dir, "bin")
        self.home = os.path.join(self.dir, "home")
        self.proj = os.path.join(self.dir, "proj")
        for d in (self.bindir, self.home, self.proj):
            os.makedirs(d)
            os.chmod(d, 0o755 if d == self.proj else 0o700)
        self.log = os.path.join(self.dir, "calls.jsonl")
        self.cfg = {}
        self.install()

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def install(self, **over):
        self.cfg.update(
            log=self.log, version="oxidepm 0.5.0-rc.4",
            toml=self.toml(["npm run dev", "python w.py", "make watch"]),
        )
        self.cfg.update(over)
        cfg_path = os.path.join(self.dir, "fake.json")
        with open(cfg_path, "w") as f:
            json.dump(self.cfg, f)
        path = os.path.join(self.bindir, "oxidepm")
        with open(path, "w") as f:
            f.write(FAKE.format(python=sys.executable, cfg=cfg_path))
        os.chmod(path, 0o755)

    def toml(self, commands):
        parts = []
        for i, c in enumerate(commands):
            parts.append(TOML.format(n="a%d" % i, cmd=json.dumps(c), dir=self.proj, port=3000 + 100 * i))
        return "\n".join(parts)

    def procfile(self, name="Procfile.dev", text="web: x\nworker: y\nz: w\n"):
        p = os.path.join(self.proj, name)
        with open(p, "w") as f:
            f.write(text)
        return p

    def calls(self):
        if not os.path.exists(self.log):
            return []
        with open(self.log) as f:
            return [json.loads(line) for line in f]

    def run_helper(self, *args, extra_env=None, path=None):
        env = {"PATH": self.bindir if path is None else path, "HOME": self.home}
        env.update(extra_env or {})
        proc = subprocess.run([sys.executable, HELPER, *args], env=env, capture_output=True,
                              text=True, timeout=60)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(proc.stdout.count("\n"), 1, "exactly one output line: %r" % proc.stdout)
        self.assertTrue(proc.stdout.endswith("\n"))
        return json.loads(proc.stdout)

    def preview(self, d=None, **kw):
        return self.run_helper("preview", self.proj if d is None else d, **kw)

    def fingerprint(self, path):
        with open(path, "rb") as f:
            return hashlib.sha256(f.read()).hexdigest()

    def apply(self, path, d=None, fp=None, **kw):
        return self.run_helper("apply", self.proj if d is None else d,
                               "--fingerprint", fp or self.fingerprint(path), **kw)


class PreviewTests(Base):
    def test_preview_lists_apps_in_file_order_and_the_two_command_lines(self):
        pf = self.procfile()
        out = self.preview()
        self.assertEqual(out["state"], "ready")
        self.assertEqual(out["dir"], os.path.realpath(self.proj))
        self.assertEqual(out["procfile"], os.path.join(os.path.realpath(self.proj), "Procfile.dev"))
        self.assertEqual(out["project"], "proj")
        self.assertEqual(out["tag"], "proj")
        self.assertEqual(out["fingerprint"], self.fingerprint(pf))
        self.assertEqual([a["name"] for a in out["apps"]], ["proj-a0", "proj-a1", "proj-a2"])
        self.assertEqual([a["port"] for a in out["apps"]], [3000, 3100, 3200])
        self.assertEqual([a["command"] for a in out["apps"]], ["npm run dev", "python w.py", "make watch"])
        real = os.path.realpath(self.proj)
        self.assertEqual(out["config_path"], os.path.join(real, "oxidepm.config.toml"))
        self.assertEqual(out["commands"], [
            "oxidepm import procfile " + os.path.join(real, "Procfile.dev"),
            "oxidepm start " + os.path.join(real, "oxidepm.config.toml"),
        ])

    def test_preview_quotes_paths_with_spaces(self):
        spaced = os.path.join(self.dir, "my proj")
        os.makedirs(spaced)
        os.chmod(spaced, 0o755)
        with open(os.path.join(spaced, "Procfile"), "w") as f:
            f.write("web: x\n")
        out = self.preview(spaced)
        self.assertEqual(out["state"], "ready")
        self.assertTrue(out["commands"][0].startswith("oxidepm import procfile '"))
        self.assertTrue(out["commands"][1].endswith("oxidepm.config.toml'"))

    def test_preview_expands_a_leading_tilde(self):
        os.symlink(self.proj, os.path.join(self.home, "work"))
        self.procfile()
        out = self.preview("  ~/work  ")
        self.assertEqual(out["state"], "ready")
        self.assertEqual(out["dir"], os.path.realpath(self.proj))

    def test_procfile_dev_wins_over_procfile(self):
        self.procfile("Procfile", "web: old\n")
        self.procfile("Procfile.dev", "web: new\n")
        out = self.preview()
        self.assertTrue(out["procfile"].endswith("Procfile.dev"))
        self.assertEqual(self.calls()[-1]["argv"][-1], out["procfile"])

    def test_plain_procfile_is_used_when_there_is_no_dev_file(self):
        self.procfile("Procfile", "web: old\n")
        self.assertTrue(self.preview()["procfile"].endswith("/Procfile"))

    def test_preview_runs_only_a_dry_import_without_force_or_dry_run(self):
        self.procfile()
        self.preview()
        argvs = [c["argv"] for c in self.calls()]
        self.assertEqual(argvs[0], ["--version"])
        self.assertEqual(argvs[1][:3], ["import", "procfile", "--stdout"])
        self.assertEqual(len(argvs), 2)
        for a in argvs:
            self.assertNotIn("--force", a)
            self.assertNotIn("--dry-run", a)
        self.assertFalse(os.path.exists(os.path.join(self.proj, "oxidepm.config.toml")))

    def test_preview_never_reads_a_dotenv_file(self):
        self.procfile()
        env_file = os.path.join(self.proj, ".env")
        with open(env_file, "w") as f:
            f.write("SECRET=1\n")
        os.chmod(env_file, 0)
        self.assertEqual(self.preview()["state"], "ready")

    def test_hostile_command_text_is_cleaned(self):
        evil = "run\x1b[31m red next‮evil\nline\x07bell"
        self.install(toml=self.toml([evil]))
        self.procfile()
        out = self.preview()
        text = json.dumps(out)
        cmd = out["apps"][0]["command"]
        for bad in ("\x1b", " ", "‮", "\n", "\x07"):
            self.assertNotIn(bad, cmd)
        self.assertNotIn("\\u001b", text)
        self.assertNotIn("\\u202e", text)
        self.assertNotIn("\\u2028", text)

    def test_markup_shaped_command_and_error_are_returned_as_bounded_text(self):
        markup = '<img src="https://example.invalid/px"> <b>run</b>'
        self.install(toml=self.toml([markup]))
        self.procfile()
        out = self.preview()
        self.assertEqual(out["state"], "ready")
        self.assertEqual(out["apps"][0]["command"], markup)
        self.install(import_code=2, import_err='<img src="https://example.invalid/err"> bad')
        err_out = self.preview()
        self.assertEqual(err_out["state"], "refused")
        self.assertEqual(err_out["message"], '<img src="https://example.invalid/err"> bad')

    def test_long_commands_are_capped_at_200_characters(self):
        self.install(toml=self.toml(["x" * 500]))
        self.procfile()
        self.assertEqual(len(self.preview()["apps"][0]["command"]), 200)

    def test_more_than_twenty_apps_are_refused(self):
        self.install(toml=self.toml(["sleep 1"] * 21))
        self.procfile()
        out = self.preview()
        self.assertEqual(out["state"], "refused")
        self.assertEqual(out["message"], "More than 20 processes in the Procfile")

    def test_importer_failure_is_refused_with_its_first_stderr_line(self):
        self.install(import_code=2, import_err="bad \x1b[1mProcfile " + "y" * 300)
        self.procfile()
        out = self.preview()
        self.assertEqual(out["state"], "refused")
        self.assertNotIn("\x1b", out["message"])
        self.assertNotIn("second line", out["message"])
        self.assertLessEqual(len(out["message"]), 160)
        self.assertTrue(out["message"].startswith("bad"))


class RefusalTests(Base):
    def refused(self, out, fragment=None):
        self.assertEqual(out["state"], "refused", out)
        self.assertTrue(out["message"])
        if fragment:
            self.assertIn(fragment, out["message"])
        self.assertEqual([c["argv"] for c in self.calls() if c["argv"][:1] != ["--version"]], [])

    def test_relative_path(self):
        self.procfile()
        self.refused(self.preview("proj"))

    def test_missing_directory(self):
        self.refused(self.preview(os.path.join(self.dir, "nope")))

    def test_file_instead_of_directory(self):
        p = self.procfile()
        self.refused(self.preview(p))

    def test_empty_directory_argument(self):
        self.refused(self.preview("   "))

    def test_world_writable_directory(self):
        self.procfile()
        os.chmod(self.proj, 0o757)
        self.refused(self.preview())

    def test_directory_owned_by_someone_else(self):
        self.procfile()
        mod = load_module()
        mod.owned_by_me = lambda st: False
        out = mod.check_dir(self.proj)
        self.assertEqual(out["state"], "refused")

    def test_no_procfile(self):
        self.refused(self.preview(), "Procfile")

    def test_symlinked_procfile(self):
        target = os.path.join(self.dir, "real-procfile")
        with open(target, "w") as f:
            f.write("web: x\n")
        os.symlink(target, os.path.join(self.proj, "Procfile.dev"))
        self.refused(self.preview())

    def test_procfile_that_is_a_directory(self):
        os.makedirs(os.path.join(self.proj, "Procfile.dev"))
        self.refused(self.preview())

    def test_oversized_procfile(self):
        self.procfile(text="web: x\n" + "#" * (64 * 1024))
        self.refused(self.preview())

    def test_existing_config_file(self):
        self.procfile()
        with open(os.path.join(self.proj, "oxidepm.config.toml"), "w") as f:
            f.write("# mine\n")
        out = self.preview()
        self.refused(out)
        self.assertEqual(out["message"],
                         "oxidepm.config.toml already exists here. Start it from a terminal: "
                         "oxidepm start oxidepm.config.toml")

    def test_missing_binary(self):
        # Runs in-process with the fallback directories emptied, so an oxidepm installed on the
        # test machine (for example /usr/bin/oxidepm) can neither be found nor run.
        self.procfile()
        mod = load_module()
        mod.SEARCH_DIRS = ()
        saved = os.environ.get("PATH")
        os.environ["PATH"] = os.path.join(self.dir, "empty")
        try:
            out = mod.handle(["preview", self.proj])
        finally:
            if saved is None:
                del os.environ["PATH"]
            else:
                os.environ["PATH"] = saved
        self.assertEqual(out["state"], "refused")
        self.assertEqual(out["message"], "oxidepm was not found")
        self.assertEqual(self.calls(), [])

    def test_fallback_directories_include_the_system_bin(self):
        # The isolation above must not hide a real lookup path from the helper.
        self.assertIn("/usr/bin", load_module().SEARCH_DIRS)

    def test_old_binary(self):
        self.procfile()
        self.install(version="oxidepm 0.4.0")
        out = self.preview()
        self.assertEqual(out["state"], "refused")
        self.assertEqual(out["message"], "Needs OxidePM 0.5 or newer")
        self.assertEqual(len(self.calls()), 1)

    def test_unreadable_version(self):
        self.procfile()
        self.install(version="hello")
        out = self.preview()
        self.assertEqual(out["state"], "refused")
        self.assertEqual(out["message"], "Could not read the oxidepm version")

    def test_unknown_mode_and_bad_arguments_still_give_one_line(self):
        out = self.run_helper("frobnicate", self.proj)
        self.assertEqual(out["state"], "refused")
        out = self.run_helper()
        self.assertEqual(out["state"], "refused")
        out = self.run_helper("apply", self.proj)
        self.assertEqual(out["state"], "refused")


class ApplyTests(Base):
    def test_apply_runs_import_then_start_in_the_directory(self):
        pf = self.procfile()
        out = self.apply(pf)
        real = os.path.realpath(self.proj)
        self.assertEqual(out["state"], "started", out)
        self.assertEqual(out["config_path"], os.path.join(real, "oxidepm.config.toml"))
        self.assertEqual(out["tag"], "proj")
        self.assertEqual(out["stop_line"], "oxidepm stop @proj")
        self.assertEqual(out["message"], "Started 3 apps")
        calls = self.calls()
        self.assertEqual([c["argv"][0] for c in calls], ["--version", "import", "start"])
        self.assertEqual(calls[1]["argv"], ["import", "procfile", os.path.join(real, "Procfile.dev")])
        self.assertEqual(calls[2]["argv"], ["start", os.path.join(real, "oxidepm.config.toml")])
        self.assertEqual(os.path.realpath(calls[1]["cwd"]), real)
        self.assertEqual(os.path.realpath(calls[2]["cwd"]), real)
        for c in calls:
            self.assertNotIn("--force", c["argv"])
            self.assertNotIn("--dry-run", c["argv"])

    def test_apply_environment_is_filtered(self):
        pf = self.procfile()
        env = {
            "OXIDEPM_ACTOR": "agent", "OXIDEPM_SOCKET": "/x/s", "OXIDEPM_SESSION_SOCKET": "/x/t",
            "OXIDEPM_HOME": os.path.join(self.dir, "ohome"), "USER": "u", "LOGNAME": "u",
            "LANG": "C", "XDG_RUNTIME_DIR": "/run/user/1", "SECRET_TOKEN": "s3cret",
        }
        out = self.apply(pf, extra_env=env)
        self.assertEqual(out["state"], "started", out)
        allowed = {"PATH", "HOME", "USER", "LOGNAME", "LANG", "XDG_RUNTIME_DIR", "OXIDEPM_HOME"}
        for c in self.calls():
            for bad in ("OXIDEPM_ACTOR", "OXIDEPM_SOCKET", "OXIDEPM_SESSION_SOCKET", "SECRET_TOKEN"):
                self.assertNotIn(bad, c["env"])
            self.assertFalse({k for k in set(c["env"]) - allowed if k.startswith("OXIDEPM_")})
            self.assertEqual(c["env"]["OXIDEPM_HOME"], env["OXIDEPM_HOME"])

    def test_oxidepm_home_is_omitted_when_unset(self):
        pf = self.procfile()
        self.apply(pf)
        for c in self.calls():
            self.assertNotIn("OXIDEPM_HOME", c["env"])

    def test_changed_procfile_runs_nothing(self):
        pf = self.procfile()
        fp = self.fingerprint(pf)
        with open(pf, "a") as f:
            f.write("extra: z\n")
        out = self.apply(pf, fp=fp)
        self.assertEqual(out["state"], "refused")
        self.assertEqual(out["message"], "The Procfile changed after the preview. Preview it again.")
        self.assertEqual([c["argv"] for c in self.calls() if c["argv"] != ["--version"]], [])

    def test_bad_fingerprint_text_runs_nothing(self):
        self.procfile()
        out = self.run_helper("apply", self.proj, "--fingerprint", "zz")
        self.assertEqual(out["state"], "refused")
        self.assertEqual([c for c in self.calls() if c["argv"] != ["--version"]], [])

    def test_apply_repeats_the_input_checks(self):
        pf = self.procfile()
        fp = self.fingerprint(pf)
        with open(os.path.join(self.proj, "oxidepm.config.toml"), "w") as f:
            f.write("# mine\n")
        out = self.apply(pf, fp=fp)
        self.assertEqual(out["state"], "refused")
        self.assertTrue(out["message"].startswith("oxidepm.config.toml already exists here"))
        self.assertEqual([c for c in self.calls() if c["argv"] != ["--version"]], [])

    def test_import_failure_means_start_is_never_called(self):
        pf = self.procfile()
        self.install(import_code=3, import_err="cannot read \x1b[0mfile")
        out = self.apply(pf)
        self.assertEqual(out["state"], "import_failed")
        self.assertNotIn("\x1b", out["message"])
        self.assertTrue(out["message"].startswith("cannot read"))
        self.assertNotIn("start", [c["argv"][0] for c in self.calls()])

    def test_start_failure_says_the_config_was_written_and_gives_the_retry_line(self):
        pf = self.procfile()
        self.install(start_code=1)
        out = self.apply(pf)
        real = os.path.realpath(self.proj)
        self.assertEqual(out["state"], "start_failed")
        self.assertIn("written", out["message"])
        self.assertIn("oxidepm start " + os.path.join(real, "oxidepm.config.toml"), out["message"])
        self.assertTrue(os.path.exists(os.path.join(self.proj, "oxidepm.config.toml")))

    def test_start_timeout_returns_start_failed(self):
        pf = self.procfile()
        self.install(start_sleep=10)
        out = self.apply(pf, extra_env={"OXIDEPM_WIDGET_START_TIMEOUT": "1"})
        self.assertEqual(out["state"], "start_failed")
        self.assertIn("Start did not finish in 60 seconds; check oxidepm status", out["message"])

    def test_start_timeout_override_cannot_exceed_sixty_seconds(self):
        mod = load_module()
        os.environ["OXIDEPM_WIDGET_START_TIMEOUT"] = "9999"
        try:
            self.assertEqual(mod.start_timeout(), 60)
            os.environ["OXIDEPM_WIDGET_START_TIMEOUT"] = "2.5"
            self.assertEqual(mod.start_timeout(), 2.5)
            os.environ["OXIDEPM_WIDGET_START_TIMEOUT"] = "junk"
            self.assertEqual(mod.start_timeout(), 60)
            os.environ["OXIDEPM_WIDGET_START_TIMEOUT"] = "-3"
            self.assertEqual(mod.start_timeout(), 60)
        finally:
            del os.environ["OXIDEPM_WIDGET_START_TIMEOUT"]


class RobustnessTests(Base):
    def test_garbage_from_the_importer_still_gives_one_valid_line(self):
        self.procfile()
        self.install(garbage=True)
        out = self.preview()
        self.assertIn(out["state"], ("refused", "error"))
        self.assertTrue(out["message"])

    def test_malformed_app_fields_are_tolerated(self):
        self.procfile()
        self.install(toml="[[apps]]\nname = 5\nargs = 7\n")
        out = self.preview()
        self.assertEqual(out["state"], "ready")
        self.assertEqual(out["apps"][0]["command"], "")
        self.assertIsNone(out["apps"][0]["port"])

    def test_helper_exception_is_reported_as_error(self):
        mod = load_module()
        def boom(*a, **k):
            raise RuntimeError("x")
        mod.check_dir = boom
        import io, contextlib
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            mod.main(["preview", self.proj])
        line = buf.getvalue()
        self.assertEqual(line.count("\n"), 1)
        self.assertEqual(json.loads(line)["state"], "error")


if __name__ == "__main__":
    unittest.main()

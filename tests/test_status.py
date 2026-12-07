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
HELPER = os.path.join(ROOT, "bin", "oxidepm-widget-status")
FIX = os.path.join(ROOT, "tests", "fixtures")
TMP_BASE = os.environ.get("TMPDIR") or tempfile.gettempdir()


def fake_binary(bindir, version="oxidepm 0.5.0-rc.4", status_out=None, status_err="", status_code=0, sleep=0,
                approvals_out=None, approvals_code=0):
    """A stand-in `oxidepm`: prints version, canned `status --json`, and optional `approvals list --json`."""
    path = os.path.join(bindir, "oxidepm")
    lines = ["#!/bin/sh"]
    lines.append('if [ "$1" = "--version" ]; then echo "%s"; exit 0; fi' % version)
    lines.append('if [ "$1" = "status" ] && [ "$2" = "--json" ]; then')
    if sleep:
        lines.append("  /usr/bin/sleep %d" % sleep)
    if status_out:
        lines.append('  /usr/bin/cat "%s"' % status_out)
    if status_err:
        lines.append("  echo '%s' >&2" % status_err)
    lines.append("  exit %d" % status_code)
    lines.append("fi")
    lines.append('if [ "$1" = "approvals" ] && [ "$2" = "list" ] && [ "$3" = "--json" ]; then')
    if approvals_out:
        lines.append('  /usr/bin/cat "%s"' % approvals_out)
    else:
        lines.append("  echo '[]'")
    lines.append("  exit %d" % approvals_code)
    lines.append("fi")
    lines.append("echo unexpected call >&2; exit 64")
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")
    os.chmod(path, 0o755)
    return path


class Base(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="widget-test-", dir=TMP_BASE)
        self.bindir = os.path.join(self.dir, "bin")
        self.home = os.path.join(self.dir, "home")
        os.makedirs(self.bindir)
        os.makedirs(self.home)

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def run_helper(self, path=None, args=()):
        env = {"PATH": self.bindir if path is None else path, "HOME": self.home}
        proc = subprocess.run([sys.executable, HELPER, *args], env=env, capture_output=True, text=True, timeout=30)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertTrue(proc.stdout.endswith("\n"))
        self.assertEqual(proc.stdout.count("\n"), 1, "exactly one output line")
        return json.loads(proc.stdout)

    def fixture(self, name):
        return os.path.join(FIX, name)


class StatusTests(Base):
    def assert_shape(self, out):
        self.assertEqual(set(out), {"state", "version", "counts", "apps", "approvals", "message"})
        self.assertEqual(
            set(out["counts"]),
            {"online", "starting", "backoff", "errored", "stopped", "held", "pending_approvals"},
        )

    def test_ok_mixed(self):
        fake_binary(self.bindir, status_out=self.fixture("ok_mixed.json"))
        out = self.run_helper()
        self.assert_shape(out)
        self.assertEqual(out["state"], "ok")
        self.assertEqual(out["version"], "0.5.0-rc.4")
        self.assertEqual(out["counts"], {
            "online": 2, "starting": 1, "backoff": 0, "errored": 1, "stopped": 1, "held": 0, "pending_approvals": 0,
        })
        api = [a for a in out["apps"] if a["name"] == "api"][0]
        self.assertEqual(api["state"], "errored")
        self.assertEqual(api["restarts"], 5)
        self.assertEqual(api["last_exit"], "code 1")
        self.assertEqual(api["memory_bytes"], 52428800)
        self.assertEqual(set(api), {
            "id", "name", "state", "pid", "restarts", "cpu", "memory_bytes", "process_count",
            "seconds_since_output", "last_exit", "hold_reason", "hold_until", "waiting_reason",
            "healthy", "health_failures",
        })

    def test_backoff(self):
        fake_binary(self.bindir, status_out=self.fixture("backoff.json"))
        out = self.run_helper()
        self.assertEqual(out["counts"]["backoff"], 1)
        self.assertEqual(out["counts"]["online"], 1)
        self.assertEqual(out["apps"][1]["last_exit"], "signal SIGSEGV")

    def test_held_and_waiting(self):
        fake_binary(self.bindir, status_out=self.fixture("held.json"))
        out = self.run_helper()
        self.assertEqual(out["counts"]["held"], 1)
        self.assertEqual(out["counts"]["stopped"], 1)
        self.assertEqual(out["counts"]["starting"], 1)
        held = out["apps"][1]
        self.assertEqual(held["hold_reason"], "waiting for approval")
        self.assertEqual(out["apps"][2]["waiting_reason"], "depends on web")

    def test_empty_registry(self):
        fake_binary(self.bindir, status_out=self.fixture("empty.json"))
        out = self.run_helper()
        self.assertEqual(out["state"], "ok")
        self.assertEqual(out["apps"], [])

    def test_missing_binary(self):
        # Runs in-process with the fallback directories emptied, so an oxidepm installed on the
        # test machine cannot be found and the test needs no skip.
        loader = importlib.machinery.SourceFileLoader("widget_status", HELPER)
        spec = importlib.util.spec_from_loader("widget_status", loader)
        mod = importlib.util.module_from_spec(spec)
        loader.exec_module(mod)
        mod.SEARCH_DIRS = ()
        saved = os.environ.get("PATH")
        os.environ["PATH"] = self.bindir
        try:
            out = mod.collect()
        finally:
            if saved is None:
                del os.environ["PATH"]
            else:
                os.environ["PATH"] = saved
        self.assert_shape(out)
        self.assertEqual(out["state"], "missing")

    def test_fallback_dir_is_searched(self):
        local = os.path.join(self.home, ".cargo", "bin")
        os.makedirs(local)
        fake_binary(local, status_out=self.fixture("empty.json"))
        out = self.run_helper(path="/nonexistent")
        self.assertEqual(out["state"], "ok")

    def test_old_version(self):
        fake_binary(self.bindir, version="oxidepm 0.4.0", status_out=self.fixture("ok_mixed.json"))
        out = self.run_helper()
        self.assertEqual(out["state"], "old")
        self.assertEqual(out["version"], "0.4.0")
        self.assertEqual(out["apps"], [])
        self.assertIn("0.5", out["message"])

    def test_prerelease_of_minimum_counts(self):
        fake_binary(self.bindir, version="oxidepm 0.5.0-rc.1", status_out=self.fixture("empty.json"))
        self.assertEqual(self.run_helper()["state"], "ok")

    def test_old_prerelease_line(self):
        fake_binary(self.bindir, version="oxidepm 0.4.1-rc.2", status_out=self.fixture("empty.json"))
        self.assertEqual(self.run_helper()["state"], "old")

    def test_daemon_down(self):
        fake_binary(self.bindir, status_err="Error: Daemon is not running (start a process with `oxidepm start`)", status_code=1)
        out = self.run_helper()
        self.assertEqual(out["state"], "daemon_down")
        self.assertEqual(out["version"], "0.5.0-rc.4")

    def test_other_failure_is_error(self):
        fake_binary(self.bindir, status_err="Error: permission denied", status_code=1)
        out = self.run_helper()
        self.assertEqual(out["state"], "error")
        self.assertNotIn("permission denied", out["message"])
        self.assertEqual(out["message"], "oxidepm status failed")

    def test_old_daemon_new_client(self):
        for text in ("Error: the running daemon is an older oxidepm; run `oxidepm kill` and retry",
                     "Error: daemon closed the connection without answering"):
            fake_binary(self.bindir, status_err=text, status_code=1)
            out = self.run_helper()
            self.assertEqual(out["state"], "daemon_old")
            self.assertIn("Restart the daemon", out["message"])
            self.assertNotIn("kill", out["message"])

    def test_malformed_json(self):
        fake_binary(self.bindir, status_out=self.fixture("malformed.json"))
        out = self.run_helper()
        self.assertEqual(out["state"], "error")
        self.assertEqual(out["apps"], [])

    def test_unsupported_schema(self):
        fake_binary(self.bindir, status_out=self.fixture("schema2.json"))
        self.assertEqual(self.run_helper()["state"], "error")

    def test_unreadable_version(self):
        fake_binary(self.bindir, version="banana", status_out=self.fixture("empty.json"))
        self.assertEqual(self.run_helper()["state"], "error")

    def test_hostile_names(self):
        fake_binary(self.bindir, status_out=self.fixture("hostile.json"))
        out = self.run_helper()
        self.assertEqual(out["state"], "ok")
        raw = json.dumps(out, ensure_ascii=False)
        for c in raw:
            self.assertFalse(ord(c) < 32 or 0x7F <= ord(c) <= 0x9F, "control character leaked: %r" % c)
        self.assertNotIn("‮", raw)
        first, second = out["apps"]
        self.assertEqual(first["name"], "evil[31mred]0;titlenameevil")
        self.assertLessEqual(len(second["name"]), 64)
        self.assertLessEqual(len(second["hold_reason"]), 160)
        self.assertNotIn("\n", second["hold_reason"])

    def test_markup_shaped_fields_remain_bounded_plain_strings(self):
        doc = {
            "schema": 1,
            "apps": [{
                "name": '<img src="https://example.invalid/tracker"><b>web</b>',
                "state": "errored",
                "restarts": 2,
                "hold_reason": '<a href="https://example.invalid">click</a>',
                "wait_reason": "<script>alert(1)</script>",
            }],
        }
        path = os.path.join(self.dir, "markup.json")
        with open(path, "w") as f:
            json.dump(doc, f)
        fake_binary(self.bindir, status_out=path)
        out = self.run_helper()
        self.assertEqual(out["state"], "ok")
        app = out["apps"][0]
        self.assertEqual(app["name"], '<img src="https://example.invalid/tracker"><b>web</b>')
        self.assertLessEqual(len(app["name"]), 64)
        self.assertEqual(app["hold_reason"], '<a href="https://example.invalid">click</a>')
        self.assertEqual(app["waiting_reason"], "<script>alert(1)</script>")

    def test_hold_with_empty_reason_still_counts(self):
        doc = {"schema": 1, "apps": [{"name": "a", "state": "stopped", "hold_reason": "\x1b\x07"}]}
        path = os.path.join(self.dir, "h.json")
        with open(path, "w") as f:
            json.dump(doc, f)
        fake_binary(self.bindir, status_out=path)
        out = self.run_helper()
        self.assertEqual(out["counts"]["held"], 1)
        self.assertEqual(out["apps"][0]["hold_reason"], "held")

    def test_unknown_state_is_kept_but_not_counted(self):
        doc = {"schema": 1, "apps": [{"name": "a", "state": "levitating"}]}
        path = os.path.join(self.dir, "u.json")
        with open(path, "w") as f:
            json.dump(doc, f)
        fake_binary(self.bindir, status_out=path)
        out = self.run_helper()
        self.assertEqual(out["apps"][0]["state"], "unknown")
        self.assertEqual(sum(out["counts"].values()), 0)

    def test_only_read_commands_run(self):
        log = os.path.join(self.dir, "calls.log")
        path = os.path.join(self.bindir, "oxidepm")
        with open(path, "w") as f:
            f.write('#!/bin/sh\necho "$@" >> "%s"\n'
                    'if [ "$1" = "--version" ]; then echo "oxidepm 0.5.0"; exit 0; fi\n'
                    'if [ "$1" = "approvals" ]; then echo "[]"; exit 0; fi\n'
                    'echo \'{"schema":1,"apps":[]}\'\n' % log)
        os.chmod(path, 0o755)
        self.assertEqual(self.run_helper()["state"], "ok")
        with open(log) as f:
            calls = [c for c in f.read().split("\n") if c]
        self.assertEqual(calls, ["--version", "status --json"])

    def test_with_approvals_lists_only_pending_and_builds_terminal_commands(self):
        approvals = [
            {
                "id": "apr_valid01",
                "state": "pending",
                "kind": "docs.publish",
                "subject": '<img src="https://example.invalid/x"> runbook',
                "requester": "ai:helper\x1b[31m",
                "purpose": "Publish\nupdated\u202e runbook",
                "expires_at": "2026-12-07T04:00:00Z",
                "handler": "runs",
            },
            {"id": "apr_done02", "state": "approved", "kind": "docs.publish", "subject": "old"},
            {"id": "bad id; rm -rf /", "state": "pending", "kind": "evil", "subject": "drop"},
        ]
        apr_path = os.path.join(self.dir, "approvals.json")
        with open(apr_path, "w") as f:
            json.dump(approvals, f)
        fake_binary(self.bindir, status_out=self.fixture("empty.json"), approvals_out=apr_path)
        out = self.run_helper(args=("--with-approvals",))
        self.assertEqual(out["state"], "ok")
        self.assertEqual(out["counts"]["pending_approvals"], 1)
        self.assertEqual(len(out["approvals"]), 1)
        item = out["approvals"][0]
        self.assertEqual(item["id"], "apr_valid01")
        self.assertEqual(item["show_line"], "oxidepm approvals show apr_valid01")
        self.assertEqual(item["approve_line"], "oxidepm approvals approve apr_valid01")
        self.assertNotIn("\x1b", item["requester"])
        self.assertNotIn("\u202e", item["purpose"])
        self.assertIn("<img", item["subject"])

    def test_approvals_failure_degrades_gracefully(self):
        fake_binary(self.bindir, status_out=self.fixture("empty.json"), approvals_code=1)
        out = self.run_helper(args=("--with-approvals",))
        self.assertEqual(out["state"], "ok")
        self.assertEqual(out["counts"]["pending_approvals"], 0)
        self.assertEqual(out["approvals"], [])


class TimeoutTest(Base):
    def test_slow_status_times_out(self):
        fake_binary(self.bindir, status_out=self.fixture("empty.json"), sleep=30)
        out = self.run_helper()
        self.assertEqual(out["state"], "error")
        self.assertIn("timed out", out["message"])


class RealOutputTest(Base):
    def test_captured_real_output(self):
        real = os.path.join(FIX, "real_status.json")
        if not os.path.exists(real):
            self.skipTest("no captured real output")
        fake_binary(self.bindir, status_out=real)
        out = self.run_helper()
        self.assertEqual(out["state"], "ok")
        self.assertEqual([(a["name"], a["state"]) for a in out["apps"]], [("tiny", "running"), ("flaky", "backoff")])
        self.assertEqual(out["counts"]["backoff"], 1)
        self.assertEqual(out["apps"][1]["last_exit"], "code 3")


if __name__ == "__main__":
    unittest.main()

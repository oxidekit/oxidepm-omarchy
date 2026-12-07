#!/bin/sh
# Structural pre-listing checks for the OxidePM Omarchy plugin.
# Pass --final before tagging/submitting to also enforce an exact git tag and no RC install pins.
set -eu

final=0
repo_dir=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --final)
            final=1
            ;;
        -h|--help)
            echo "Usage: scripts/prelist-check.sh [--final] [repo-dir]"
            exit 0
            ;;
        *)
            if [ -z "$repo_dir" ]; then
                repo_dir="$1"
            else
                echo "unexpected argument: $1" >&2
                exit 2
            fi
            ;;
    esac
    shift
done

if [ -z "$repo_dir" ]; then
    repo_dir=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
else
    repo_dir=$(CDPATH='' cd -- "$repo_dir" && pwd)
fi

cd "$repo_dir"

fail() {
    echo "PRELIST FAIL: $*" >&2
    exit 1
}

# 1. Manifest validation via Omarchy's validator when installed.
if command -v omarchy-plugin-validate >/dev/null 2>&1; then
    omarchy-plugin-validate . >/dev/null || fail "omarchy-plugin-validate rejected manifest"
fi

# 2. Structural manifest, changelog, README, symlink, size, and helper checks.
python3 -B - "$repo_dir" "$final" <<'PY'
import json
import os
import re
import stat
import sys
from pathlib import Path

root = Path(sys.argv[1])
final = sys.argv[2] == "1"

def fail(msg):
    sys.stderr.write(f"PRELIST FAIL: {msg}\n")
    sys.exit(1)

manifest_path = root / "manifest.json"
if not manifest_path.is_file():
    fail("missing manifest.json")
try:
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
except Exception as exc:
    fail(f"invalid manifest.json: {exc}")

if manifest.get("schemaVersion") != 1:
    fail("manifest schemaVersion must be 1")

plugin_id = manifest.get("id", "")
if not isinstance(plugin_id, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", plugin_id):
    fail(f"invalid plugin id: {plugin_id!r}")
if ".." in plugin_id or plugin_id.startswith("omarchy."):
    fail(f"disallowed plugin id: {plugin_id!r}")

if manifest.get("license") != "Apache-2.0":
    fail(f"manifest license must be Apache-2.0 (got {manifest.get('license')!r})")
if not (root / "LICENSE").is_file():
    fail("missing LICENSE file")

bar_widget = manifest.get("barWidget")
if not isinstance(bar_widget, dict) or not bar_widget.get("defaultSection"):
    fail("manifest barWidget.defaultSection must be set")

version = manifest.get("version", "")
if not isinstance(version, str) or not version:
    fail("manifest version must be non-empty")

changelog_path = root / "CHANGELOG.md"
if not changelog_path.is_file():
    fail("missing CHANGELOG.md")
changelog_text = changelog_path.read_text(encoding="utf-8")
m = re.search(r"^##\s+\[?([0-9]+\.[0-9]+\.[0-9A-Za-z.-]+)\]?", changelog_text, re.MULTILINE)
if not m:
    fail("CHANGELOG.md has no version heading")
if m.group(1) != version:
    fail(f"manifest version {version!r} does not match top CHANGELOG version {m.group(1)!r}")

# No symlinks and no files over 1 MiB outside .git.
for dirpath, dirnames, filenames in os.walk(root, followlinks=False):
    dirnames[:] = [d for d in dirnames if d != ".git"]
    for name in list(dirnames) + list(filenames):
        p = Path(dirpath) / name
        st = os.lstat(p)
        if stat.S_ISLNK(st.st_mode):
            fail(f"symlink not allowed: {p.relative_to(root)}")
        if stat.S_ISREG(st.st_mode) and st.st_size > 1024 * 1024:
            fail(f"file exceeds 1 MiB: {p.relative_to(root)} ({st.st_size} bytes)")

# README checks: no placeholder, no TODO, all relative links exist.
readme_path = root / "README.md"
if not readme_path.is_file():
    fail("missing README.md")
readme_text = readme_path.read_text(encoding="utf-8")
if "<repo-url>" in readme_text:
    fail("README.md still contains <repo-url> placeholder")
if re.search(r"\bTODO\b", readme_text):
    fail("README.md contains TODO")

for match in re.finditer(r"!?\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)", readme_text):
    target = match.group(1)
    if re.match(r"^[a-zA-Z][a-zA-Z0-9+.-]*://", target) or target.startswith("#") or target.startswith("mailto:"):
        continue
    rel = target.split("#", 1)[0]
    if rel and not (root / rel).exists():
        fail(f"README.md links to missing path: {rel}")

# Helpers compile cleanly and have executable bits.
bin_dir = root / "bin"
if not bin_dir.is_dir():
    fail("missing bin/ directory")
helpers = sorted(p for p in bin_dir.iterdir() if p.is_file() and not p.name.endswith(".pyc"))
if not helpers:
    fail("no helpers found in bin/")
for helper in helpers:
    if not os.access(helper, os.X_OK):
        fail(f"helper is not executable: {helper.relative_to(root)}")
    src = helper.read_text(encoding="utf-8")
    try:
        compile(src, str(helper), "exec")
    except SyntaxError as exc:
        fail(f"helper syntax error in {helper.name}: {exc}")

if final:
    for fname in ("README.md", "Panel.qml"):
        fpath = root / fname
        if fpath.is_file() and "OXIDEPM_VERSION=" in fpath.read_text(encoding="utf-8"):
            fail(f"{fname} contains OXIDEPM_VERSION= in --final mode")
PY

# 3. Clean git working tree (and exact tag in --final mode).
if command -v git >/dev/null 2>&1 && [ -d .git ]; then
    dirty=$(git status --porcelain)
    if [ -n "$dirty" ]; then
        fail "git working tree is not clean"
    fi
    if [ "$final" -eq 1 ]; then
        git describe --tags --exact-match >/dev/null 2>&1 || fail "HEAD is not on an exact git tag (--final)"
    fi
else
    fail "not a git repository"
fi

echo "PRELIST OK"

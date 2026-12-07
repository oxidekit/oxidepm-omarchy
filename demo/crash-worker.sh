#!/bin/sh
# Sends SIGKILL to the running worker PID reported by `oxidepm status --json`.
# Never uses pkill or process-name matching.
set -eu

target="${1:-}"
oxidepm_bin="${OXIDEPM_BIN:-oxidepm}"

if ! command -v "$oxidepm_bin" >/dev/null 2>&1; then
    echo "oxidepm was not found on PATH" >&2
    exit 1
fi

status_json=$("$oxidepm_bin" status --json)

resolved=$(printf '%s' "$status_json" | python3 -c '
import json, sys

target = sys.argv[1]
try:
    doc = json.load(sys.stdin)
except ValueError:
    sys.stderr.write("oxidepm status --json returned invalid JSON\n")
    sys.exit(2)

if not isinstance(doc, dict) or doc.get("schema") != 1 or not isinstance(doc.get("apps"), list):
    sys.stderr.write("unsupported status JSON schema\n")
    sys.exit(2)

match = None
for app in doc["apps"]:
    if not isinstance(app, dict):
        continue
    name = app.get("name")
    if not isinstance(name, str):
        continue
    if target:
        if name == target:
            match = app
            break
    elif name.endswith("-worker"):
        match = app
        break

if match is None:
    label = target or "*-worker"
    sys.stderr.write(f"no app matched {label}\n")
    sys.exit(1)

name = match["name"]
pid = match.get("pid")
if isinstance(pid, bool) or not isinstance(pid, int) or pid <= 1:
    sys.stderr.write(f"app {name} has no running PID\n")
    sys.exit(1)

print(f"{name}\t{pid}")
' "$target")

app_name=$(printf '%s' "$resolved" | cut -f1)
app_pid=$(printf '%s' "$resolved" | cut -f2)

kill -KILL "$app_pid"
echo "Sent SIGKILL to $app_name (PID $app_pid)"

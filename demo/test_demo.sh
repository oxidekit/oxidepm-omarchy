#!/bin/sh
# Offline test for demo/crash-worker.sh and demo/reset.sh using a fake oxidepm binary.
set -eu

repo_root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
tmp_base="${TMPDIR:-/var/tmp}"
work=$(mktemp -d "$tmp_base/oxidepm-demo-test.XXXXXX")
sleep_pid=""

cleanup() {
    if [ -n "$sleep_pid" ] && kill -0 "$sleep_pid" 2>/dev/null; then
        kill -KILL "$sleep_pid" 2>/dev/null || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT INT TERM

mkdir -p "$work/bin" "$work/proj"
calls="$work/calls.log"
: > "$calls"

# Start one disposable process we own so crash-worker.sh has a real PID to signal.
sleep 60 &
sleep_pid=$!

cat > "$work/status.json" <<EOF
{"schema":1,"apps":[{"id":1,"name":"demo-web","state":"running","pid":999999},{"id":2,"name":"demo-worker","state":"running","pid":$sleep_pid},{"id":3,"name":"demo-dead","state":"stopped","pid":null}]}
EOF

cat > "$work/bin/oxidepm" <<EOF
#!/bin/sh
echo "\$@" >> "$calls"
if [ "\$1" = "status" ] && [ "\$2" = "--json" ]; then
    cat "$work/status.json"
    exit 0
fi
if [ "\$1" = "stop" ]; then
    exit 0
fi
echo "unexpected call: \$*" >&2
exit 64
EOF
chmod +x "$work/bin/oxidepm"

# 1. crash-worker.sh refuses an unknown app name without signaling sleep_pid.
if OXIDEPM_BIN="$work/bin/oxidepm" "$repo_root/demo/crash-worker.sh" nope >/dev/null 2>&1; then
    echo "FAIL: crash-worker.sh accepted unknown app" >&2
    exit 1
fi
kill -0 "$sleep_pid" 2>/dev/null || { echo "FAIL: sleep_pid died on unknown app" >&2; exit 1; }

# 2. crash-worker.sh refuses an app with null PID.
if OXIDEPM_BIN="$work/bin/oxidepm" "$repo_root/demo/crash-worker.sh" demo-dead >/dev/null 2>&1; then
    echo "FAIL: crash-worker.sh accepted null PID" >&2
    exit 1
fi

# 3. crash-worker.sh signals the exact worker PID.
out=$(OXIDEPM_BIN="$work/bin/oxidepm" "$repo_root/demo/crash-worker.sh")
case "$out" in
    *"demo-worker (PID $sleep_pid)"*) ;;
    *) echo "FAIL: unexpected output: $out" >&2; exit 1 ;;
esac
wait "$sleep_pid" 2>/dev/null || true
if kill -0 "$sleep_pid" 2>/dev/null; then
    echo "FAIL: sleep_pid still alive after crash-worker.sh" >&2
    exit 1
fi
sleep_pid=""

# 4. reset.sh does nothing when answer is not y/Y.
: > "$calls"
printf '# config\n' > "$work/proj/oxidepm.config.toml"
printf 'n\n' | DEMO_PROJECT_DIR="$work/proj" OXIDEPM_BIN="$work/bin/oxidepm" "$repo_root/demo/reset.sh" demo >/dev/null
[ -f "$work/proj/oxidepm.config.toml" ] || { echo "FAIL: reset.sh deleted config on n" >&2; exit 1; }
[ ! -s "$calls" ] || { echo "FAIL: reset.sh called oxidepm on n" >&2; exit 1; }

# 5. reset.sh stops @tag and deletes config on y.
printf 'y\n' | DEMO_PROJECT_DIR="$work/proj" OXIDEPM_BIN="$work/bin/oxidepm" "$repo_root/demo/reset.sh" demo >/dev/null
[ ! -e "$work/proj/oxidepm.config.toml" ] || { echo "FAIL: reset.sh left config behind on y" >&2; exit 1; }
grep -qx 'stop @demo' "$calls" || { echo "FAIL: reset.sh did not call stop @demo" >&2; exit 1; }

echo "demo tests ok"

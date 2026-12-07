#!/bin/sh
# Runs helper/panel/prelist tests, demo kit tests, Omarchy plugin validation, qmllint, and prelist checks.
set -eu
cd "$(dirname "$0")/.."
status=0

echo "== helper tests"
python3 -B -I -m unittest discover -s tests -v || status=1

echo "== demo tests"
if [ -x demo/test_demo.sh ]; then
    ./demo/test_demo.sh || status=1
else
    echo "demo/test_demo.sh not found: skipped"
fi

echo "== omarchy-plugin-validate"
if command -v omarchy-plugin-validate >/dev/null 2>&1; then
    omarchy-plugin-validate . && echo "manifest valid" || status=1
else
    echo "omarchy-plugin-validate not found: skipped"
fi

echo "== qmllint"
QMLLINT=$(command -v qmllint 2>/dev/null || true)
[ -n "$QMLLINT" ] || [ ! -x /usr/lib/qt6/bin/qmllint ] || QMLLINT=/usr/lib/qt6/bin/qmllint
if [ -n "$QMLLINT" ]; then
    # Quickshell and Omarchy types are not visible to qmllint outside the shell, so only syntax errors
    # (nonzero exit) fail the check; unresolved-import warnings are expected and filtered from the output.
    if "$QMLLINT" Panel.qml >/dev/null 2>&1; then
        echo "Panel.qml: no syntax errors"
    else
        "$QMLLINT" Panel.qml || true
        status=1
    fi
else
    echo "qmllint not found: skipped"
fi

echo "== prelist-check"
if [ -x scripts/prelist-check.sh ]; then
    ./scripts/prelist-check.sh || status=1
else
    echo "scripts/prelist-check.sh not found: skipped"
fi

[ "$status" -eq 0 ] && echo "CHECK OK" || echo "CHECK FAILED"
exit "$status"

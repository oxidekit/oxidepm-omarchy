#!/bin/sh
# Stops the demo project apps and removes demo/project/oxidepm.config.toml after confirmation.
set -eu

script_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
project_dir="${DEMO_PROJECT_DIR:-$script_dir/project}"
tag="${1:-$(basename -- "$project_dir")}"
config_file="$project_dir/oxidepm.config.toml"
oxidepm_bin="${OXIDEPM_BIN:-oxidepm}"

echo "This will:"
echo "  1. Run: $oxidepm_bin stop @$tag"
echo "  2. Delete: $config_file (if present)"
printf 'Continue? [y/N] '

if ! IFS= read -r reply; then
    echo "Cancelled."
    exit 0
fi

case "$reply" in
    y|Y)
        ;;
    *)
        echo "Cancelled."
        exit 0
        ;;
esac

"$oxidepm_bin" stop "@$tag"
if [ -f "$config_file" ]; then
    rm -- "$config_file"
    echo "Removed $config_file"
else
    echo "No config file at $config_file"
fi

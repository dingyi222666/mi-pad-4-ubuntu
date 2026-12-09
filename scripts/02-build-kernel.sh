#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
workspace=${1:?pass workspace directory}
output=${2:-$workspace/artifacts/kernel}

exec bash "$repo_root/kernel/build.sh" "$workspace" "$output"

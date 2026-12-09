#!/usr/bin/env bash
set -euo pipefail

# Build all patched userspace driver and desktop packages from pinned source.
# Usage: scripts/03-build-packages.sh <workspace>

repo_root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
workspace=$(realpath -- "${1:?pass workspace directory}")
out="$workspace/artifacts"

bash "$repo_root/packages/hypryou-nix/build.sh"    "$workspace" "$out/hypryou-nix"
bash "$repo_root/packages/mesa-ubuntu/build.sh"    "$workspace" "$out/mesa-ubuntu"
bash "$repo_root/packages/qcom-va-driver/build.sh" "$workspace" "$out/qcom-va-driver"
bash "$repo_root/packages/wifi-daemons/build.sh"   "$workspace" "$out/wifi-daemons"
if [[ ${CLOVER_BUILD_SENSOR_PROXY:-yes} == yes ]]; then
    bash "$repo_root/packages/iio-sensor-proxy/build.sh" "$workspace" "$out/iio-sensor-proxy"
fi
echo "[packages] All packages built in $out"

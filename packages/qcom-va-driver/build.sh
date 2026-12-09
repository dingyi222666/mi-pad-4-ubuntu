#!/usr/bin/env bash
set -euo pipefail

# Build Qualcomm Venus VA-API driver (msm_drv_video.so) with H.264 encode + decode for Clover LTE.
# Usage: packages/qcom-va-driver/build.sh <workspace> <output-dir>

repo_root=$(cd -- "$(dirname -- "$0")/../.." && pwd -P)
here=$(cd -- "$(dirname -- "$0")" && pwd -P)
# shellcheck source=../../config/versions.env
source "$repo_root/config/versions.env"

workspace=$(realpath -- "${1:?pass workspace directory}")
output=$(realpath -m -- "${2:?pass output directory for VA-API driver}")
archive="$workspace/downloads/qcom-va-driver-${QCOM_VA_REV}.tar.gz"
test -f "$archive" || { echo "Missing $archive; run make fetch first." >&2; exit 1; }
printf '%s  %s\n' "$QCOM_VA_SHA256" "$archive" | sha256sum -c -

jobs=${CLOVER_JOBS:-$(nproc)}
if (( jobs > 8 )); then jobs=8; fi

mkdir -p "$(dirname -- "$output")"
publish=$(mktemp -d "$(dirname -- "$output")/.qcom-va-driver.XXXXXX")
trap 'rm -rf "$publish"' EXIT

docker run --rm -i --platform linux/arm64 \
    --mount "type=bind,src=$archive,dst=/upstream.tar.gz,readonly" \
    --mount "type=bind,src=$here,dst=/patches,readonly" \
    --mount "type=bind,src=$publish,dst=/output" \
    "$UBUNTU_ARM64_BUILDER_IMAGE" \
    bash -s -- "$jobs" "$UBUNTU_PORTS_MIRROR" <<'BUILD'
set -euo pipefail
jobs=$1
mirror=$2
[[ $(dpkg --print-architecture) == arm64 ]]
export DEBIAN_FRONTEND=noninteractive
if [[ -n $mirror && -f /etc/apt/sources.list.d/ubuntu.sources ]]; then
    sed -i "s|http://ports.ubuntu.com/ubuntu-ports|${mirror}|g" /etc/apt/sources.list.d/ubuntu.sources
fi

apt-get -q update
apt-get -qy --no-install-recommends install build-essential meson ninja-build pkgconf patch libva-dev libdrm-dev

work=$(mktemp -d /tmp/vaapi.XXXXXX)
mkdir "$work/source"
tar -xf /upstream.tar.gz -C "$work/source" --strip-components=1
patch --batch --fuzz=0 -p1 -d "$work/source" < /patches/qcom-va-driver-clover-venus.patch
patch --batch --fuzz=0 -p1 -d "$work/source" < /patches/qcom-va-driver-clover-h264-decode.patch
patch --batch --fuzz=0 -p1 -d "$work/source" < /patches/qcom-va-driver-clover-venus-direct-qp.patch

meson setup "$work/build" "$work/source" -Dbuildtype=release \
    -Dgpu_copy=disabled -Dcdsp_vpp=disabled -Dvulkan_vpp=disabled
meson compile -C "$work/build" -j"$jobs"

install -m 0644 "$work/build/v4l2_drv_video.so" /output/msm_drv_video.so
install -m 0644 "$work/source/LICENSE" /output/LICENSE
cd /output
sha256sum msm_drv_video.so LICENSE > SHA256SUMS
sha256sum -c SHA256SUMS
BUILD

rm -rf "$output"
mv -T "$publish" "$output"
echo "[qcom-va-driver] Built Venus VA-API driver in $output"

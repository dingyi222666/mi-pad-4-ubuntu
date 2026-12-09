#!/usr/bin/env bash
set -euo pipefail

# Build patched Ubuntu 24.04 ARM64 iio-sensor-proxy (.deb) with buffered IIO support.
# Replaces the upstream package cleanly without requiring any systemd ExecStart drop-in.
# Usage: packages/iio-sensor-proxy/build.sh <workspace> <output-dir>

repo_root=$(cd -- "$(dirname -- "$0")/../.." && pwd -P)
here=$(cd -- "$(dirname -- "$0")" && pwd -P)
# shellcheck source=../../config/versions.env
source "$repo_root/config/versions.env"

workspace=$(realpath -- "${1:?pass workspace directory}")
output=$(realpath -m -- "${2:?pass output directory for iio-sensor-proxy .deb}")
patchfile="$here/iio-sensor-proxy-3.5-buffered-iio.patch"
test -f "$patchfile"

jobs=${CLOVER_JOBS:-$(nproc)}
if (( jobs > 8 )); then jobs=8; fi

mkdir -p "$(dirname -- "$output")"
publish=$(mktemp -d "$(dirname -- "$output")/.sensor-proxy.XXXXXX")
trap 'rm -rf "$publish"' EXIT

docker run --rm -i --platform linux/arm64 \
    --mount "type=bind,src=$patchfile,dst=/buffered-iio.patch,readonly" \
    --mount "type=bind,src=$publish,dst=/output" \
    "$UBUNTU_ARM64_BUILDER_IMAGE" \
    bash -s -- "$jobs" "$UBUNTU_PORTS_MIRROR" <<'BUILD'
set -euo pipefail
jobs=$1
mirror=$2
[[ $(dpkg --print-architecture) == arm64 ]]
export DEBIAN_FRONTEND=noninteractive DEB_BUILD_OPTIONS="parallel=$jobs noautodbgsym"

if [[ -f /etc/apt/sources.list.d/ubuntu.sources ]]; then
    sed -i 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/ubuntu.sources
    if [[ -n $mirror ]]; then
        sed -i "s|http://ports.ubuntu.com/ubuntu-ports|${mirror}|g" /etc/apt/sources.list.d/ubuntu.sources
    fi
fi

apt-get -q update
apt-get -qy --no-install-recommends install dpkg-dev build-essential devscripts locales-all
apt-get -qy --no-install-recommends build-dep iio-sensor-proxy

work=$(mktemp -d /tmp/sensor-proxy.XXXXXX)
cd "$work"
apt-get source iio-sensor-proxy
srcdir=$(find "$work" -mindepth 1 -maxdepth 1 -type d -name 'iio-sensor-proxy-*' | head -n 1)
cd "$srcdir"
install -D -m 0644 /buffered-iio.patch debian/patches/clover-buffered-iio.patch
printf '\n%s\n' clover-buffered-iio.patch >> debian/patches/series
patch --batch --forward --fuzz=0 -p1 < debian/patches/clover-buffered-iio.patch
base_ver=$(dpkg-parsechangelog -S Version)
DEBFULLNAME='Clover local build' DEBEMAIL='clover@localhost' \
    dch --newversion "${base_ver}+clover1" --distribution noble \
    'Enable buffered IIO ALS/accel support for Qualcomm SMGR sensors.'
dpkg-buildpackage --build=binary --no-sign -j"$jobs"

cd "$work"
mv ./iio-sensor-proxy_*.deb /output/
cd /output
sha256sum ./*.deb > SHA256SUMS
sha256sum -c SHA256SUMS
BUILD

rm -rf "$output"
mv -T "$publish" "$output"
echo "[iio-sensor-proxy] Built patched .deb package in $output"

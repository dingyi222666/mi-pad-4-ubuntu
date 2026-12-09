#!/usr/bin/env bash
set -euo pipefail

# Build upstream Qualcomm userspace firmware/modem helpers (tqftpserv, diag-router) for ARM64.
# Usage: packages/wifi-daemons/build.sh <workspace> <output-dir>

repo_root=$(cd -- "$(dirname -- "$0")/../.." && pwd -P)
# shellcheck source=../../config/versions.env
source "$repo_root/config/versions.env"

workspace=$(realpath -- "${1:?pass workspace directory}")
output=$(realpath -m -- "${2:?pass output directory for wifi daemons}")
tqftp_archive="$workspace/downloads/tqftpserv-${TQFTPSERV_REV}.tar.gz"
diag_archive="$workspace/downloads/diag-${DIAG_REV}.tar.gz"

test -f "$tqftp_archive" || { echo "Missing $tqftp_archive; run make fetch first." >&2; exit 1; }
test -f "$diag_archive" || { echo "Missing $diag_archive; run make fetch first." >&2; exit 1; }
printf '%s  %s\n%s  %s\n' \
    "$TQFTPSERV_SHA256" "$tqftp_archive" \
    "$DIAG_SHA256" "$diag_archive" | sha256sum -c -

jobs=${CLOVER_JOBS:-$(nproc)}
if (( jobs > 8 )); then jobs=8; fi

mkdir -p "$(dirname -- "$output")"
publish=$(mktemp -d "$(dirname -- "$output")/.wifi-daemons.XXXXXX")
trap 'rm -rf "$publish"' EXIT

docker run --rm -i --platform linux/arm64 \
    --mount "type=bind,src=$tqftp_archive,dst=/tqftpserv.tar.gz,readonly" \
    --mount "type=bind,src=$diag_archive,dst=/diag.tar.gz,readonly" \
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
apt-get -qy --no-install-recommends install build-essential meson ninja-build pkgconf libqrtr-dev libudev-dev

work=$(mktemp -d /tmp/wifi-daemons.XXXXXX)
mkdir "$work/tqftpserv" "$work/diag"
tar -xzf /tqftpserv.tar.gz -C "$work/tqftpserv" --strip-components=1
tar -xzf /diag.tar.gz -C "$work/diag" --strip-components=1

meson setup "$work/tqftpserv/out" "$work/tqftpserv" -Dbuildtype=release
ninja -C "$work/tqftpserv/out" -j"$jobs" tqftpserv
make -C "$work/diag" -j"$jobs" HAVE_LIBQRTR=1 HAVE_LIBUDEV=1 diag-router

install -m 0755 "$work/tqftpserv/out/tqftpserv" /output/tqftpserv
install -m 0755 "$work/diag/diag-router" /output/diag-router
cd /output
sha256sum tqftpserv diag-router > SHA256SUMS
sha256sum -c SHA256SUMS
BUILD

rm -rf "$output"
mv -T "$publish" "$output"
echo "[wifi-daemons] Built tqftpserv and diag-router in $output"

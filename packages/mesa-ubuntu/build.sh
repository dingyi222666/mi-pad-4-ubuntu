#!/usr/bin/env bash
set -euo pipefail

# Build patched Ubuntu 24.04 ARM64 Mesa 25.2.8 (.deb) with the Freedreno A512 2D blit backport.
# Usage: packages/mesa-ubuntu/build.sh <workspace> <output-dir>

repo_root=$(cd -- "$(dirname -- "$0")/../.." && pwd -P)
here=$(cd -- "$(dirname -- "$0")" && pwd -P)
# shellcheck source=../../config/versions.env
source "$repo_root/config/versions.env"

workspace=$(realpath -- "${1:?pass workspace directory}")
output=$(realpath -m -- "${2:?pass output directory for Ubuntu Mesa .deb packages}")
patchfile="$here/mesa-25.2.8-a512-blit-backport.patch"
test -f "$patchfile"

jobs=${CLOVER_JOBS:-$(nproc)}
if (( jobs > 8 )); then jobs=8; fi

mkdir -p "$workspace/downloads/mesa-ubuntu-src" "$(dirname -- "$output")"
publish=$(mktemp -d "$(dirname -- "$output")/.mesa-ubuntu.XXXXXX")
trap 'rm -rf "$publish"' EXIT

docker run --rm -i --platform linux/arm64 \
    --mount "type=bind,src=$workspace/downloads/mesa-ubuntu-src,dst=/src-cache" \
    --mount "type=bind,src=$patchfile,dst=/a512.patch,readonly" \
    --mount "type=bind,src=$publish,dst=/output" \
    "$UBUNTU_ARM64_BUILDER_IMAGE" \
    bash -s -- "$UBUNTU_MESA_VERSION" "$UBUNTU_MESA_LOCAL_SUFFIX" "$jobs" "$UBUNTU_PORTS_MIRROR" <<'BUILD'
set -euo pipefail
version=$1
suffix=$2
jobs=$3
mirror=$4
[[ $(dpkg --print-architecture) == arm64 ]]
export DEBIAN_FRONTEND=noninteractive DEB_BUILD_OPTIONS="parallel=$jobs noautodbgsym"

# Enable deb-src entries in Ubuntu 24.04 deb822 sources
if [[ -f /etc/apt/sources.list.d/ubuntu.sources ]]; then
    sed -i 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/ubuntu.sources
    if [[ -n $mirror ]]; then
        sed -i "s|http://ports.ubuntu.com/ubuntu-ports|${mirror}|g" /etc/apt/sources.list.d/ubuntu.sources
    fi
fi

apt-get -q update
apt-get -qy --no-install-recommends install dpkg-dev build-essential devscripts ca-certificates

metadata="mesa_${version}.dsc"
if [[ ! -f "/src-cache/$metadata" ]]; then
    (cd /src-cache && apt-get source --download-only "mesa=${version}")
fi
test -f "/src-cache/$metadata"

apt-get -qy --no-install-recommends build-dep "/src-cache/$metadata"
work=$(mktemp -d /tmp/mesa-build.XXXXXX)
cd "$work"
dpkg-source -x "/src-cache/$metadata" mesa
cd mesa
install -m 0644 /a512.patch debian/patches/clover-a512-blit.patch
printf '\n%s\n' clover-a512-blit.patch >> debian/patches/series
patch --batch --forward --fuzz=0 -p1 < debian/patches/clover-a512-blit.patch
DEBFULLNAME='Clover local build' DEBEMAIL='clover@localhost' \
    dch --newversion "${version}${suffix}" --distribution noble \
    'Backport the A5xx 2D blit correction from Mesa MR !45483.'
dpkg-buildpackage --build=binary --no-sign -j"$jobs"

cd "$work"
mv ./*.deb /output/
cd /output
for pkg in mesa-libgallium libegl-mesa0 libgl1-mesa-dri libgbm1; do
    test -f "${pkg}_${version}${suffix}_arm64.deb"
done
sha256sum ./*.deb > SHA256SUMS
sha256sum -c SHA256SUMS
BUILD

rm -rf "$output"
mv -T "$publish" "$output"
echo "[mesa-ubuntu] Built patched Ubuntu Mesa packages in $output"

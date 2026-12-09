#!/usr/bin/env bash
set -euo pipefail

# Build a paired Android boot.img matching the compiled kernel and rootfs UUID.
# Usage: scripts/05-build-bootimg.sh <workspace> <kernel-dir> <orig-boot.img> [emmc|sd] [bt-mac-file]

repo_root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
# shellcheck source=../config/versions.env
source "$repo_root/config/versions.env"

workspace=$(realpath -- "${1:?pass workspace directory}")
kernel_dir=$(realpath -- "${2:?pass built kernel directory}")
orig_boot=$(realpath -- "${3:?pass original Clover boot.img backup}")
mode=${4:-emmc}
bt_mac=${5:-}
rootfs_dir=${CLOVER_ROOTFS_DIR:-$workspace/artifacts/rootfs-$mode}
emmc_path=${CLOVER_EMMC_IMAGE_PATH:-var/lib/clover-emmc/root.ext4}
output="$rootfs_dir/boot-clover-${mode}.img"

extra_args=()
if [[ -n $bt_mac ]]; then
    extra_args+=(--bt-mac-file "$(realpath -- "$bt_mac")")
fi

exec python3 "$repo_root/boot/pack-bootimg.py" \
    --repo "$repo_root" \
    --workspace "$workspace" \
    --kernel-dir "$kernel_dir" \
    --rootfs-dir "$rootfs_dir" \
    --original-boot "$orig_boot" \
    --mode "$mode" \
    --release "$LINUX_RELEASE" \
    --busybox-deb "$BUSYBOX_DEB" \
    --busybox-sha256 "$BUSYBOX_SHA256" \
    --emmc-image-path "$emmc_path" \
    --output "$output" \
    "${extra_args[@]}"

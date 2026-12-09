#!/usr/bin/env bash
set -euo pipefail

# Static validation for the repository: shell/python syntax, patch sanity, and hygiene rules.
repo_root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
cd "$repo_root"

echo "[check] Verifying shell script syntax..."
while IFS= read -r -d '' f; do
    bash -n "$f"
done < <(find kernel packages scripts tests -type f -name '*.sh' -print0)
bash -n rootfs/usr/local/bin/clover-sunshine

for f in boot/initramfs/init \
         rootfs/usr/local/bin/clover-chrome \
         rootfs/usr/local/bin/clover-desktop-control \
         rootfs/usr/local/bin/clover-desktop-session \
         rootfs/usr/local/bin/clover-hypryou-session \
         rootfs/usr/local/sbin/clover-charge \
         rootfs/usr/local/sbin/clover-touch \
         rootfs/opt/clover-optional/usb-gadget/clover-usb-gadget; do
    sh -n "$f"
done

echo "[check] Verifying Python syntax..."
while IFS= read -r -d '' f; do
    python3 -m py_compile "$f"
done < <(find boot packages tests -type f -name '*.py' -print0)

echo "[check] Verifying kernel/series entries exist..."
while IFS= read -r line; do
    [[ -z $line || $line == \#* ]] && continue
    test -s "kernel/$line" || { echo "Missing patch in kernel/series: $line" >&2; exit 1; }
done < kernel/series

echo "[check] Verifying hygiene rules (no bytecode, no noblit workaround, no removed hacky services)..."
! find . -path ./.git -prune -o \( -name '*.pyc' -o -name '__pycache__' -o -name '.DS_Store' \) -print | grep -q .
! grep -Eq 'FD_MESA_DEBUG=.*noblit' rootfs/usr/local/bin/clover-chrome
! test -e rootfs/etc/systemd/system/clover-input-bridge.service
! test -e rootfs/etc/systemd/system/clover-wifi-mss.service

echo "[check] All repository checks passed."

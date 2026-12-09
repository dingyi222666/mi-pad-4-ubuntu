#!/usr/bin/env python3
"""Pack a verified Android boot.img pairing our kernel + DTB with the unified BusyBox initramfs."""

import argparse
import gzip
import hashlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import uuid
import zlib
from pathlib import Path

PAGE = 4096


def check(cond: bool, msg: str) -> None:
    if not cond:
        raise SystemExit(msg)


def verify_android_header(path: Path) -> tuple[int, ...]:
    data = path.read_bytes()[:PAGE]
    check(len(data) == PAGE and data[:8] == b"ANDROID!", f"{path}: not an Android boot image")
    fields = struct.unpack_from("<10I", data, 8)
    check(fields[7] == PAGE and fields[8] in (0, 1, 2), f"{path}: unsupported Android boot header")
    check((fields[1], fields[3], fields[6]) == (0x8000, 0x1000000, 0x100),
          f"{path}: unexpected Clover load addresses")
    check(fields[0] > 0 and fields[2] > 0 and path.stat().st_size >= PAGE + fields[0] + fields[2],
          f"{path}: truncated boot image")
    return fields


def main() -> None:
    parser = argparse.ArgumentParser(description="Build paired Clover Android boot.img (eMMC or microSD)")
    parser.add_argument("--repo", type=Path, required=True)
    parser.add_argument("--workspace", type=Path, required=True)
    parser.add_argument("--kernel-dir", type=Path, required=True)
    parser.add_argument("--rootfs-dir", type=Path, required=True)
    parser.add_argument("--original-boot", type=Path, required=True)
    parser.add_argument("--mode", choices=("emmc", "sd"), required=True)
    parser.add_argument("--release", required=True)
    parser.add_argument("--busybox-deb", required=True)
    parser.add_argument("--busybox-sha256", required=True)
    parser.add_argument("--emmc-image-path", default="var/lib/clover-emmc/root.ext4")
    parser.add_argument("--bt-mac-file", type=Path, default=None)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    verify_android_header(args.original_boot)
    subprocess.run(["sha256sum", "-c", "KERNEL-SHA256SUMS"], cwd=args.kernel_dir, check=True)
    subprocess.run(["sha256sum", "-c", "ROOTFS-SHA256SUMS"], cwd=args.rootfs_dir, check=True)

    root_uuid_raw = (args.rootfs_dir / "ROOTFS-UUID").read_text(encoding="ascii").strip()
    check(bool(re.fullmatch(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}", root_uuid_raw))
          and uuid.UUID(root_uuid_raw).int != 0, f"Invalid ROOTFS-UUID: {root_uuid_raw}")
    root_uuid_hex = root_uuid_raw.replace("-", "")

    kernel_id_expected = hashlib.sha256((args.kernel_dir / "KERNEL-SHA256SUMS").read_bytes()).hexdigest()
    kernel_id_rootfs = hashlib.sha256((args.rootfs_dir / "KERNEL-SHA256SUMS").read_bytes()).hexdigest()
    check(kernel_id_expected == kernel_id_rootfs,
          "Kernel manifest mismatch between kernel-dir and rootfs-dir; rebuild rootfs against this kernel")

    dtb = args.kernel_dir / "sdm660-xiaomi-clover.dtb"
    compat = subprocess.check_output(["fdtget", "-t", "s", str(dtb), "/", "compatible"], text=True).strip()
    check(compat == "xiaomi,clover-lte qcom,sdm660", f"Unexpected DTB compatible: {compat}")

    busybox_path = args.workspace / "downloads" / args.busybox_deb
    check(hashlib.sha256(busybox_path.read_bytes()).hexdigest() == args.busybox_sha256,
          "BusyBox .deb SHA-256 mismatch")

    with tempfile.TemporaryDirectory() as td:
        stage = Path(td)

        # Optional per-device factory Bluetooth MAC injection into DTB
        if args.bt_mac_file and str(args.bt_mac_file):
            mac = args.bt_mac_file.read_bytes()
            check(len(mac) == 6 and any(mac) and not (mac[0] & 1), "Invalid 6-byte factory BT MAC")
            patched_dtb = stage / "clover.dtb"
            shutil.copy(dtb, patched_dtb)
            bt_node = "/soc@0/serial@c1af000/bluetooth"
            bt_compat = subprocess.check_output(
                ["fdtget", "-t", "s", str(patched_dtb), bt_node, "compatible"], text=True
            ).strip()
            check(bt_compat == "qcom,wcn3990-bt", f"Unexpected BT node compatible: {bt_compat}")
            subprocess.run(
                ["fdtput", "-t", "bx", str(patched_dtb), bt_node, "local-bd-address",
                 *(f"{b:02x}" for b in reversed(mac))],
                check=True,
            )
            dtb = patched_dtb

        subprocess.run(["dpkg-deb", "-x", str(busybox_path), str(stage / "bb")], check=True)
        (busybox_bin,) = (stage / "bb").rglob("busybox")

        initrd_root = stage / "initrd"
        for d in ("bin", "dev", "proc", "sys", "newroot"):
            (initrd_root / d).mkdir(parents=True)
        shutil.copy(busybox_bin, initrd_root / "bin/busybox")
        shutil.copy(args.repo / "boot/initramfs/init", initrd_root / "init")
        (initrd_root / "init").chmod(0o755)
        (initrd_root / "root-mode").write_text(f"{args.mode}\n", encoding="ascii")
        (initrd_root / "root-uuid.hex").write_text(f"{root_uuid_hex}\n", encoding="ascii")
        (initrd_root / "kernel-id.hex").write_text(f"{kernel_id_expected}\n", encoding="ascii")

        entries = [
            "bin", "bin/busybox", "dev", "proc", "sys", "newroot",
            "init", "root-mode", "root-uuid.hex", "kernel-id.hex",
        ]
        if args.mode == "emmc":
            (initrd_root / "root-image.path").write_text(f"{args.emmc_image_path}\n", encoding="ascii")
            entries.append("root-image.path")

        cpio_data = subprocess.run(
            ["cpio", "-o", "-H", "newc", "--owner=0:0", "--quiet"],
            cwd=initrd_root,
            input=("\n".join(entries) + "\n").encode("ascii"),
            stdout=subprocess.PIPE,
            check=True,
        ).stdout
        ramdisk = stage / "initramfs.gz"
        ramdisk.write_bytes(gzip.compress(cpio_data, mtime=0))

        kernel_gz = args.kernel_dir / f"Image-{args.release}.gz"
        payload = stage / "Image.gz-dtb"
        payload.write_bytes(kernel_gz.read_bytes() + dtb.read_bytes())

        boot_tmp = stage / "boot.img"
        subprocess.run(
            [
                sys.executable, str(args.repo / "boot/mkbootimg.py"),
                "--header_version", "0", "--base", "0", "--pagesize", str(PAGE),
                "--kernel_offset", "0x8000", "--ramdisk_offset", "0x1000000",
                "--tags_offset", "0x100", "--second_offset", "0xf00000",
                "--kernel", str(payload), "--ramdisk", str(ramdisk),
                "--cmdline", "console=tty0 loglevel=5",
                "-o", str(boot_tmp),
            ],
            check=True,
        )

        fields = verify_android_header(boot_tmp)
        check(boot_tmp.stat().st_size < 64 * 1024**2, "Packed boot.img exceeds 64 MiB partition limit")
        raw = boot_tmp.read_bytes()
        inflater = zlib.decompressobj(31)
        inflater.decompress(raw[PAGE : PAGE + fields[0]])
        check(inflater.eof and inflater.unused_data == dtb.read_bytes(), "Packed DTB verification failed")

        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_bytes(raw)

    digest = hashlib.sha256(args.output.read_bytes()).hexdigest()
    manifest = args.output.parent / f"{args.output.stem}.sha256"
    manifest.write_text(f"{digest}  {args.output.name}\n", encoding="ascii")
    print(f"[boot] Built {args.output} (mode={args.mode}, root_uuid={root_uuid_raw}, sha256={digest})")
    print("[boot] Always test first with: fastboot boot " + str(args.output))


if __name__ == "__main__":
    main()

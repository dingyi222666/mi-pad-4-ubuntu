# Build, Export, and Flashing Workflow

## 1. Authoritative Local Repo (macOS) → Windows/WSL Export

Develop, edit, and commit cleanly in `/Users/dingyi/projects/custom_projects/mi-pad-4-ubuntu` on macOS, then export a verified `git archive` tarball to Windows/WSL:

```bash
make check
make export-wsl
# Optional overrides:
# make export-wsl WIN_HOST=dingyi@10.114.41.218 WIN_DEST='G:\projects\mi-pad-4-ubuntu\build-src'
```

`scripts/export-to-wsl.sh` packs `git archive HEAD`, verifies SHA-256 on Windows, and extracts cleanly into `G:\projects\mi-pad-4-ubuntu\build-src` (visible inside WSL2 as `/mnt/g/projects/mi-pad-4-ubuntu/build-src`).

## 2. Full From-Scratch Build (WSL2 Ubuntu / Linux)

Store large build workspaces and outputs on `E:` (e.g. `/mnt/e/clover-work`), keeping `G:\wsl\ext4.vhdx` lean.

### Host Prerequisites (WSL2 Ubuntu)

```bash
sudo apt-get update
sudo apt-get install -y \
  build-essential bc bison flex libssl-dev libelf-dev cpio gzip zstd \
  gcc-aarch64-linux-gnu device-tree-compiler e2fsprogs dosfstools \
  curl gpg python3 docker.io qemu-user-static binfmt-support
```

Ensure Docker daemon is running with `linux/arm64` binfmt support enabled.

### Build Stages

```bash
cd /mnt/g/projects/mi-pad-4-ubuntu/build-src
export WORK=/mnt/e/clover-work

# 1. Fetch & verify all pinned upstream tarballs and public firmware
make WORK="$WORK" fetch

# 2. Cross-compile kernel, DTB, and signed modules
# Add CLOVER_DISABLE_TOUCH=yes if building for a tablet with a damaged touchscreen digitizer
make WORK="$WORK" kernel

# 3. Build patched Mesa (Ubuntu .deb + Nix HyprYou/Mesa 26.3.1), Venus VA-API, Wi-Fi helpers, sensor-proxy
make WORK="$WORK" packages

# 4. Build clean from-scratch rootfs image (emmc or sd)
# Pass LOCAL_FIRMWARE=/path/to/device-firmware for private Venus/audio/Wi-Fi board-2.bin/sensor blobs
sudo make WORK="$WORK" \
  ROOT_TARGET=emmc \
  ROOT_SIZE_GIB=12 \
  ADMIN_USER=cloveradmin \
  SSH_PUBKEY=/path/to/id_ed25519.pub \
  LOCAL_FIRMWARE=/path/to/clover-firmware-local \
  rootfs

# 5. Build paired Android boot.img (strictly matches kernel + rootfs UUID)
make WORK="$WORK" \
  ROOT_TARGET=emmc \
  ORIG_BOOT=/path/to/original-clover-boot.img \
  boot
```

## 3. Safe Testing & Flashing Rules

1. **Always verify USB enumeration first** (`adb devices` / `fastboot devices`).
2. **Never format `userdata`, never overwrite `recovery`, never touch persist/modem/GPT.**
3. **Always trial-boot first** with `fastboot boot boot-clover-emmc.img` (RAM-only, does not overwrite the `boot` partition).
4. Verify over SSH:
   - Root UUID matches `ROOTFS-UUID`
   - Both Mesa stacks report `FD512` and pass A512 blit (`tests/hardware/probe-clover-a512-blit.py`)
   - Chrome renders glyphs cleanly without `FD_MESA_DEBUG=noblit`
   - Hyprland/HyprYou desktop (200% landscape), display DPMS wake, Wi-Fi, audio, and SSH all work
5. Only flash `fastboot flash boot boot-clover-emmc.img` after trial-boot validation passes and recovery access is verified. Keep your known-good previous `boot.img` backup to roll back at any time.

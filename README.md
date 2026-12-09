# Mi Pad 4 (clover) Ubuntu 24.04 ARM64 Port

Native mainline Linux + Ubuntu 24.04 ARM64 port for **Xiaomi Mi Pad 4 8-inch LTE** (`xiaomi,clover-lte`, Snapdragon 660, Adreno 512, BOE NT51021 1200×1920 panel).
*Not for Mi Pad 4 Plus or 8-inch Wi-Fi variants.*

## Highlights

- **Pure driver/upstream-patch architecture**: hardware enablement lives in kernel patches, board DTS, Mesa patches, and VA-API driver patches—no custom polling daemons or fragile snapshot-patching chains.
- **Dual-stack Freedreno A512 2D blit fix (Mesa MR !45483)**:
  - Ubuntu system Mesa `25.2.8+clover1` (backport) for Chrome and system apps (no `FD_MESA_DEBUG=noblit` workaround).
  - Nix desktop Mesa `26.3.1` (upstream MR !45483) bundled with Hyprland + HyprYou.
- **Desktop**: Hyprland + HyprYou (Material You), landscape 200% scale, Labwc fallback.
- **Hardware acceleration**: Adreno 512 (Freedreno GL/GLES 3.1), Qualcomm Venus H.264/HEVC V4L2 + VA-API H.264 decode & encode, AppArmor, Docker, 1.5 GiB zstd zram.

## Repository Layout

| Path | Purpose |
| --- | --- |
| [`config/versions.env`](config/versions.env) | Single source of truth for all pinned upstream revisions, URLs, and SHA-256 digests |
| [`kernel/`](kernel/) | Mainline SDM660 kernel driver patches (`series`), board DTSIs, Kconfig fragment, and cross-build script |
| [`packages/`](packages/) | Self-contained builds for patched Mesa (Ubuntu `.deb` + unified Nix HyprYou/Mesa 26.3.1), Venus VA-API, `iio-sensor-proxy`, and Qualcomm Wi-Fi helpers |
| [`rootfs/`](rootfs/) | Declarative root filesystem overlay (`/etc`, `/usr/share/alsa/ucm2`, session scripts, Labwc fallback) |
| [`boot/`](boot/) | Unified BusyBox initramfs (supports both eMMC image-on-userdata and microSD) and Android `boot.img` packer |
| [`scripts/`](scripts/) | Reproducible build pipeline (`01-fetch` → `05-build-bootimg`), static repo checks, and `git archive` export to Windows/WSL |
| [`assets/wallpapers/`](assets/wallpapers/) | Default HyprYou wallpaper and attribution |
| [`tests/`](tests/) | Core hardware, graphics (A512 blit / Chrome glyphs / Venus), audio, DPMS, and Wi-Fi verification suites |
| [`docs/`](docs/) | Architecture, build workflow, hardware status, and Freedreno A512 blit notes |

Experimental/unfinished work (Sunshine/Moonlight streaming prototypes, Adreno 512 OpenGL 3.2 geometry-shader compute lowering, CAMSS camera tests) lives on the separate `exp/sunshine-camera` branch to keep `main` clean and reproducible.

## Quick Start

```bash
# On macOS: validate repo and export clean git archive to Windows/WSL
make check
make export-wsl

# Inside WSL2 Ubuntu (or Linux host): build everything from scratch
cd /mnt/g/projects/mi-pad-4-ubuntu/build-src
make WORK=/mnt/e/clover-work fetch
make WORK=/mnt/e/clover-work kernel
make WORK=/mnt/e/clover-work packages
sudo make WORK=/mnt/e/clover-work ROOT_TARGET=emmc SSH_PUBKEY=/path/to/id_ed25519.pub rootfs
make WORK=/mnt/e/clover-work ROOT_TARGET=emmc ORIG_BOOT=/path/to/stock-boot.img boot
```

See [docs/BUILD.md](docs/BUILD.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/HARDWARE.md](docs/HARDWARE.md), and [docs/FREEDRENO-A512-BLIT.md](docs/FREEDRENO-A512-BLIT.md).

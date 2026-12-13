# Mi Pad 4 (clover) Ubuntu 24.04 ARM64 Port

<p align="center">
  <strong>English</strong> | <a href="README.zh-CN.md">简体中文</a>
</p>

Native mainline Linux (`7.2.15-sdm660-clover`) + **Ubuntu 24.04 ARM64** port for **Xiaomi Mi Pad 4 8-inch LTE** (`xiaomi,clover-lte`, Snapdragon 660, Adreno 512, 8-inch BOE NT51021 `1200×1920` panel).

> **Device compatibility:** Specifically built and verified for the **8-inch LTE** model (`xiaomi,clover-lte`) with the BOE NT51021 panel. *Not for Mi Pad 4 Plus or 8-inch Wi-Fi-only variants without board DTS/panel adjustments.*

## Highlights

- **Clean driver & upstream-patch architecture**: Hardware enablement lives in mainline kernel patches, board DTSIs, Mesa patches, and VA-API driver patches — no custom polling daemons, no fragile snapshot-patching chains, and no permanently running streaming services.
- **Adreno 512 Freedreno graphics fixes (hardware-accelerated across both stacks)**:
  - **2D Blit fix (Mesa MR !45483)**: Replaces A512's broken `CP_BLIT(BLIT_OP_COPY)` path with equal-size `BLIT_OP_SCALE` in both Ubuntu system Mesa `25.2.8+clover1` (backport) and Nix desktop Mesa `26.3.1` (upstream MR !45483). Passes 56/56 texture/FB copies and 4/4 buffer copies on hardware with `FD_MESA_DEBUG=noblit` removed.
  - **Chrome small-SVG / toolbar icon fix**: Uses `FD_MESA_DEBUG=sysmem` in [`clover-chrome`](rootfs/usr/local/bin/clover-chrome) to avoid Freedreno A5xx GMEM depth/stencil tile-restore corruption while keeping full FD512 GPU rasterization, compositing, WebGL2, VA-API decode, and MR !45483 2D blits enabled.
- **Qualcomm Venus hardware video codec (`qcom-va-driver`)**:
  - Mainline V4L2 HFI3 + SDM660 shared-clock PM fixes plus [`qcom-va-driver-clover-venus-direct-qp.patch`](packages/qcom-va-driver/qcom-va-driver-clover-venus-direct-qp.patch) (direct WC DMA-BUF import, full-resolution CBR `MAX_QP` cap, optional HEVC encode).
- **Desktop & Headless-Friendly Design**:
  - **Desktop**: Hyprland + HyprYou (Material You), landscape `200%` scale, Labwc fallback.
  - **On-demand Sunshine remote desktop**: Optional [`clover-sunshine`](rootfs/usr/local/bin/clover-sunshine) CLI using system Venus VA-API (`1280×800@60fps` verified over USB Ethernet) with **zero background service overhead** when stopped.
  - **Headless / SSH / Bot-ready**: OpenSSH (key-only), USB Ethernet gadget (`172.16.42.1/24`), Wi-Fi power-save disabled via NetworkManager, AppArmor enforcing, Docker (`arm64`), and 1.5 GiB zstd ZRAM.

## Hardware Status Summary

| Subsystem | Status | Notes |
| --- | --- | --- |
| Display & GPU (Adreno 512) | **Working** | BOE 8" NT51021 DSI (`1200×1920`), Freedreno `FD512` GL/GLES 3.1, 6-step GPU `devfreq` (`19.2–588 MHz`), DPU DPMS wake verified |
| Freedreno A512 Blit & Chrome | **Fixed** | Dual-stack MR !45483 + Chrome `sysmem` fix; full GPU compositing/rasterization/WebGL2 |
| Video Codec (Venus V4L2 / VA-API) | **Working** | H.264 1080p decode + H.264/HEVC hardware encode with direct WC input & CBR QP cap |
| Wi-Fi (WCN3990 / `ath10k_snoc`) | **Working** | 2.4/5 GHz DHCP, VHT80, NM power-save off (`wifi.powersave=2`). *Note: some phone hotspots can trigger periodic firmware latency spikes; use USB Ethernet for low-latency streaming.* |
| USB Ethernet Gadget (`usb0`) | **Working** | `172.16.42.1/24` via ConfigFS + `systemd-networkd` (<1 ms latency, reliable SSH & streaming) |
| Audio (TAS2557 + UCM2) | **Working** | Speakers + microphone via ALSA UCM2 & PipeWire |
| Sensors (Qualcomm SMGR IIO) | **Working** | Accel, gyro, mag, buffered ALS via `qcom-smgr` + patched `iio-sensor-proxy` |
| Charging & Status LED | **Working** | PM660 charging, `inhibit-charge` telemetry, kernel LED trigger |
| CPU DVFS (`qcom-cpufreq-hw` + CPRh) | **Working** | Full SDM660 OS-programmed OSM scaling (`300–1843.2 MHz` Silver / `300–2208.0 MHz` Gold, `schedutil`, open-loop fused CPRh voltages) + 70 °C thermal `cooling-maps` |
| Touchscreen (FT5406) | **Optional** | 10-point driver patch included; pass `CLOVER_DISABLE_TOUCH=yes` for units with broken digitizers |
| Bluetooth / Camera / Cellular | **Partial / Exp.** | BT HCI works with injected BD_ADDR; CAMSS lives on `exp/sunshine-camera` |

See [`docs/HARDWARE.md`](docs/HARDWARE.md) for the full matrix.

## Repository Layout

| Path | Purpose |
| --- | --- |
| [`config/versions.env`](config/versions.env) | Single source of truth for all pinned upstream revisions, URLs, and SHA-256 digests |
| [`kernel/`](kernel/) | Mainline SDM660 kernel driver patches (`series`), board DTSIs, Kconfig fragment, and cross-build script |
| [`packages/`](packages/) | Self-contained builds for patched Mesa (Ubuntu `.deb` + unified Nix HyprYou/Mesa `26.3.1`), Venus VA-API, Sunshine patch, `iio-sensor-proxy`, and Qualcomm Wi-Fi helpers |
| [`rootfs/`](rootfs/) | Declarative root filesystem overlay (`/etc`, `/usr/share/alsa/ucm2`, session scripts, `clover-chrome`, `clover-sunshine`, Labwc fallback) |
| [`boot/`](boot/) | Unified BusyBox initramfs (supports both eMMC image-on-`userdata` and microSD) and Android `boot.img` packer |
| [`scripts/`](scripts/) | Reproducible build pipeline (`01-fetch` → `05-build-bootimg`), static repo checks, and `git archive` export helper |
| [`assets/wallpapers/`](assets/wallpapers/) | Wallpaper slot and third-party attribution notes |
| [`tests/`](tests/) | Hardware, Freedreno A512 blit, Chrome GPU/glyph, Venus codec, audio, DPMS, and Wi-Fi verification suites |
| [`docs/`](docs/) | Architecture, build & flashing guide, hardware matrix, and Freedreno A512 blit technical notes |

## Quick Start

### 1. Build from Scratch (Linux or WSL2 Ubuntu)

```bash
# Validate repository scripts & patches
make check

# Fetch & verify all pinned upstream sources
make WORK=/path/to/clover-work fetch

# Cross-compile mainline kernel, DTB, and signed modules
make WORK=/path/to/clover-work kernel

# Build patched Mesa (Ubuntu + Nix), HyprYou, Venus VA-API, and Wi-Fi helpers
make WORK=/path/to/clover-work packages

# Build clean from-scratch rootfs image (emmc or sd)
sudo make WORK=/path/to/clover-work \
  ROOT_TARGET=emmc \
  SSH_PUBKEY=/path/to/id_ed25519.pub \
  LOCAL_FIRMWARE=/path/to/device-firmware \
  rootfs

# Build paired Android boot.img (matches kernel + rootfs UUID)
make WORK=/path/to/clover-work \
  ROOT_TARGET=emmc \
  ORIG_BOOT=/path/to/stock-boot.img \
  boot
```

> **Optional macOS → Windows/WSL export:**
> ```bash
> make export-wsl WIN_HOST=user@windows-host WIN_DEST='C:\clover-build\build-src'
> ```

### 2. Daily Usage (SSH / Bots + On-Demand Remote Desktop)

```bash
# Connect over USB Ethernet (recommended for headless bots & maintenance)
ssh cloveradmin@172.16.42.1

# Optional: start/stop hardware-accelerated Sunshine only when you need GUI streaming
sudo clover-sunshine start        # H.264 VA-API (default, max QP=30)
sudo clover-sunshine start hevc   # Optional HEVC VA-API (max QP=34)
clover-sunshine status
sudo clover-sunshine stop         # Zero background overhead when stopped
```

## Documentation

- [Build, Export, and Flashing Workflow](docs/BUILD.md)
- [Architecture & Minimal Services Policy](docs/ARCHITECTURE.md)
- [Hardware Status Matrix](docs/HARDWARE.md)
- [Freedreno Adreno 512 2D Blit Fix Notes](docs/FREEDRENO-A512-BLIT.md)
- [On-Demand Sunshine Setup](packages/sunshine/README.md)

## Disclaimer & Credits

- **Do not format `userdata` or overwrite `recovery`** — always trial-boot with `fastboot boot` first before flashing `boot`.
- Built on upstream [sdm660-mainline/linux](https://github.com/sdm660-mainline/linux), [GlassineOS/linux](https://github.com/GlassineOS/linux) & [SoMainline](https://github.com/SoMainline/linux) (SDM660 CPRh/OSM CPU DVFS), [Mesa](https://gitlab.freedesktop.org/mesa/mesa), [radxa-pkg/qcom-va-driver](https://github.com/radxa-pkg/qcom-va-driver), [Hyprland](https://hyprland.org/), [HyprYou](https://github.com/koeqaife/hyprland-material-you), and [LizardByte/Sunshine](https://github.com/LizardByte/Sunshine).
- Private Qualcomm firmware blobs extracted from the stock device are **not** included in this repository.

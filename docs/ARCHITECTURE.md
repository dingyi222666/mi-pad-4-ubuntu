# Architecture & Design Principles

This repository follows a clean four-layer ARM64 Linux device port structure (inspired by postmarketOS, Mobian, Armbian, and `ubuntu-rockchip`):

1. **Kernel & Board DTS (`kernel/`)**
   - Pinned `sdm660-mainline` Linux source + ordered `kernel/series` driver patches + declarative `kernel/config/clover.fragment`.
   - BOE 8-inch NT51021 panel initialization is a proper unified diff (`kernel/patches/display/panel-nt51021-boe-8inch-stock.patch`), not a code-rewriting script.
   - Verified hardware fixes graduated into default `series`: DPU `< 5` DPMS wake fix, Venus HFI3 encoder compat, Venus SDM660 shared-clock runtime PM fix, ath10k WCN3990 QMI/VHT80/WMI fixes, qcom-smgr buffered IIO fixes, PM660 SMBX telemetry, SDM660 CPRh + SAW v4.1 L2 AVS + OS-programmed OSM CPU frequency scaling (`300–1843.2 MHz` Silver / `300–2208.0 MHz` Gold + 70 °C thermal cooling maps in `clover-cpufreq.dtsi`), and FT5406 10-point full-frame touch reporting (with optional `CLOVER_DISABLE_TOUCH=yes` DT disable for damaged digitizers).

2. **Patched Driver & Userspace Packages (`packages/`)**
   - **`mesa-ubuntu/`**: Ubuntu 24.04 Mesa `25.2.8` with Freedreno A512 2D blit backport built as standard `.deb` packages (`+clover1`).
   - **`hypryou-nix/`**: Unified Nix expression producing Hyprland + **patched Mesa 26.3.1 (upstream MR !45483)** + patched HyprYou in a single atomic closure (`/opt/clover-hypryou`).
   - **`qcom-va-driver/`**: Qualcomm Venus VA-API driver (`msm_drv_video.so`) with H.264/HEVC decode & encode, direct WC DMA-BUF import, and full-resolution CBR `MAX_QP` cap for Clover LTE.
   - **`sunshine/`**: Upstream Sunshine `wlr-screencopy` capture-pool & frame-pacing patch, paired with the strictly on-demand `clover-sunshine` CLI (no permanent systemd service).
   - **`iio-sensor-proxy/`**: Built as a standard patched `.deb` replacing upstream `iio-sensor-proxy` directly (no systemd `ExecStart` drop-in hack).
   - **`wifi-daemons/`**: Upstream Qualcomm `tqftpserv` and `diag-router` binaries.

3. **Declarative Rootfs Overlay (`rootfs/`) — Minimal Services Policy**
   - Prefer **kernel drivers, udev rules, `/etc/fstab`, `systemd-networkd`, and standard upstream packages** over custom daemon scripts:
     - **Removed** `clover-input-bridge.service` (Python virtual trackpad / `/proc/interrupts` polling / power-key interceptor). Power button is routed natively via `logind` (`HandlePowerKey=ignore`) → Hyprland `XF86PowerOff`. Touch issues are handled in the kernel driver or DT.
     - **Removed** `clover-wifi-firmware.service` and `clover-wifi-mss.service` shell polling. Factory `modem` partition mounts declaratively via `/etc/fstab`; standard Qualcomm `rmtfs` + `tqftpserv` + `diag-router` + `modules-load.d` handle firmware delivery; NetworkManager disables Wi-Fi power-save via `99-clover-wifi-powersave-off.conf`.
     - **Removed** `clover-notification-led` and `clover-power-action` sudo wrappers. Charging LED uses the kernel `qcom-battery-charging-or-full` DTS trigger; Fastboot/Recovery reboot uses standard `systemctl reboot bootloader|recovery`.
     - **Removed** `FD_MESA_DEBUG=noblit` Chrome workaround; both Mesa stacks contain the hardware A512 blit fix (MR !45483), and `clover-chrome` uses `FD_MESA_DEBUG=sysmem` only to avoid A5xx GMEM depth/stencil tile-restore corruption while preserving full GPU acceleration.
     - **No background streaming daemon**: `clover-sunshine` is strictly on-demand CLI (`start`/`stop`/`status`/`logs`), leaving headless SSH workloads completely idle.
     - Optional USB RNDIS gadget (`CLOVER_USB_GADGET=yes`) only sets up ConfigFS; IP `172.16.42.1/24` is managed declaratively by `systemd-networkd`.

4. **Unified Boot & Reproducible Image Assembly (`boot/`, `scripts/`)**
   - Every rootfs (`emmc` or `sd`) is built cleanly from `ubuntu-base-24.04.5` with a fresh UUID and SHA-256 manifest—never patched on top of an old tablet snapshot.
   - `boot/initramfs/init` supports both eMMC image-on-`userdata` (`var/lib/clover-emmc/root.ext4`) and microSD partition boot from the same source tree.

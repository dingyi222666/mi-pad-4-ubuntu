# Hardware Status · Mi Pad 4 (8-inch LTE, BOE NT51021)

Only features verified on physical `xiaomi,clover-lte` hardware are marked as working. New clean-built images must still complete a cold-boot hardware regression pass before permanent flashing.

| Subsystem | Verified Status | Notes & Remaining Validation |
| --- | --- | --- |
| Display & GPU (Adreno 512) | **Working** | BOE 8-inch NT51021 DSI panel (`1200×1920`, landscape 200% in Hyprland/HyprYou). Freedreno `FD512` GL 3.1 / GLES 3.1 + GLES compute. DPU `< 5` DPMS teardown fix passed 5-cycle DPMS wake tests. |
| Freedreno A512 2D Blit | **Fixed** | Mesa MR !45483 (Nix Mesa `26.3.1`) and Ubuntu Mesa `25.2.8` backport pass 56/56 texture/FB copies, 4/4 buffer copies, and 17/17 Bilibili Chrome labels with `noblit` unset. Needs full image cold-boot regression. |
| Video Codec (Qualcomm Venus) | **Working (H.264)** | V4L2 H.264/HEVC decode & encode verified with HFI3 + SDM660 shared-clock PM patches; VA-API `msm_drv_video.so` passes Chrome 1080p30 H.264 decode and hardware encode. |
| Wi-Fi (WCN3990 / ath10k) | **Working** | 2.4/5 GHz association, DHCP, VHT80, AP mode verified with board `board-2.bin` + `rmtfs`/`tqftpserv`/`diag-router`. Needs cold-boot check under new `/etc/fstab` + standard units. |
| Audio (TAS2557 + UCM2) | **Working** | Speaker playback and microphone capture verified via ALSA UCM2 + PipeWire. 3.5 mm jack hotplug regression pending. |
| Sensors (Qualcomm SMGR IIO) | **Working** | Accel, gyro, mag, and buffered ALS verified via `qcom-smgr` + patched `iio-sensor-proxy`. Needs cold-boot regression with `.deb` package. |
| Charging & Status LED | **Working** | PM660 charging, `inhibit-charge` telemetry, and kernel `qcom-battery-charging-or-full` LED trigger verified. S3 suspend remains disabled by default (DPMS only). |
| Touchscreen (FT5406) | **Partial / HW damaged on test unit** | 10-point full-frame kernel driver patch verified; set `CLOVER_DISABLE_TOUCH=yes` for units with physically defective digitizers. |
| Bluetooth (WCN3990) | **Partial** | HCI bring-up works with per-unit `local-bd-address` injected into DTB via `--bt-mac-file`. A2DP/HID persistence still needs full regression. |
| AppArmor, Docker, ZRAM | **Working** | AppArmor enforcing, ARM64 Docker containers, and 1.5 GiB zstd `zram0` verified. |
| Vulkan (Turnip) / OpenCL | **Unsupported** | Mesa Turnip does not support Adreno A5xx; Rusticl reports missing features. |
| Camera / Cellular / GNSS | **Experimental** | CAMSS RAW10 capture lives on `exp/sunshine-camera`; cellular data/voice and outdoor GNSS fixes are not enabled in default images. |

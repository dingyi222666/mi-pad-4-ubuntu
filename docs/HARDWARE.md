# Hardware Status · Mi Pad 4 (8-inch LTE, BOE NT51021)

Only features verified on physical `xiaomi,clover-lte` hardware are marked as working. New clean-built images should still complete a cold-boot hardware regression pass before permanent flashing.

| Subsystem | Verified Status | Notes & Remaining Validation |
| --- | --- | --- |
| Display & GPU (Adreno 512) | **Working** | BOE 8-inch NT51021 DSI panel (`1200×1920`, landscape 200% in Hyprland/HyprYou). Freedreno `FD512` GL 3.1 / GLES 3.1 + GLES compute. Full 6-step GPU `devfreq` (`19.2–588 MHz`, `simple_ondemand`, thermal cooling device bound). DPU `< 5` DPMS teardown fix passed 5-cycle DPMS wake tests. |
| Freedreno A512 2D Blit & Chrome | **Fixed** | Mesa MR !45483 (Nix Mesa `26.3.1`) and Ubuntu Mesa `25.2.8+clover1` backport pass 56/56 texture/FB copies and 4/4 buffer copies with `noblit` unset. `clover-chrome` sets `FD_MESA_DEBUG=sysmem` to avoid Freedreno A5xx GMEM depth/stencil tile-restore corruption on small SVG/toolbar icons while keeping full FD512 GPU rasterization, compositing, WebGL2, VA-API decode, and MR !45483 2D blits enabled. |
| Video Codec (Qualcomm Venus) | **Working** | V4L2 H.264/HEVC decode & encode verified with HFI3 + SDM660 shared-clock PM patches. Patched VA-API `msm_drv_video.so` (`qcom-va-driver-clover-venus-direct-qp.patch`) enables WC direct DMA-BUF input and full-resolution CBR `MAX_QP` cap (default 30 H.264 / 34 HEVC), verified on hardware at `1280×800@60fps` (18 Mbps H.264) via on-demand `clover-sunshine` + Moonlight. |
| Wi-Fi (WCN3990 / `ath10k_snoc`) | **Working** | 2.4/5 GHz association, DHCP, VHT80, AP mode verified with board `board-2.bin` + `rmtfs`/`tqftpserv`/`diag-router`, and `99-clover-wifi-powersave-off.conf` (`wifi.powersave=2`). *Known caveat:* some phone 5 GHz hotspots exhibit periodic (~1.4 s) firmware TX/RX latency spikes; use USB Ethernet (`172.16.42.1`) for latency-sensitive remote desktop streaming. |
| USB Ethernet Gadget (`usb0`) | **Working** | ConfigFS RNDIS gadget + `systemd-networkd` (`172.16.42.1/24`), `<1 ms` RTT, zero packet loss over 19+ minute 60 fps Sunshine streaming and stable SSH maintenance. |
| CPU DVFS (`qcom-cpufreq-hw` + CPRh + SAW4.1) | **Working** | Full SDM660 speed-bin 1 OS-programmed OSM scaling via `qcom_cpr3` (open-loop fused voltages) + `qcom-cpufreq-hw`: Silver (`cpu0/5/6/7`, 8 OPPs `300–1843.2 MHz`) and Gold (`cpu1/2/3/4`, 7 OPPs `300–2208.0 MHz`), `schedutil` governor, Energy Model enabled, and 70 °C thermal `cooling-maps` verified under 8-core SHA-256 stress (linear throughput scaling to 801k SHA-256/s at 2.208 GHz; steady ~69–71 °C under sustained 8-core load). |
| Audio (TAS2557 + UCM2) | **Working** | Speaker playback and microphone capture verified via ALSA UCM2 + PipeWire. 3.5 mm jack hotplug regression pending. |
| Sensors (Qualcomm SMGR IIO) | **Working** | Accel, gyro, mag, and buffered ALS verified via `qcom-smgr` + patched `iio-sensor-proxy`. |
| Charging & Status LED | **Working** | PM660 charging, `inhibit-charge` telemetry, and kernel `qcom-battery-charging-or-full` LED trigger verified. S3 suspend remains disabled by default (DPMS only). |
| Touchscreen (FT5406) | **Optional** | 10-point full-frame kernel driver patch verified; set `CLOVER_DISABLE_TOUCH=yes` (or blacklist `edt_ft5x06`) for units with physically defective digitizers. |
| Bluetooth (WCN3990) | **Partial** | HCI bring-up works with per-unit `local-bd-address` injected into DTB via `--bt-mac-file`. A2DP/HID persistence still needs full regression. |
| AppArmor, Docker, ZRAM | **Working** | AppArmor enforcing, ARM64 Docker containers, and 1.5 GiB zstd `zram0` verified. |
| Vulkan (Turnip) / OpenCL | **Unsupported** | Mesa Turnip does not support Adreno A5xx; Rusticl reports missing features. |
| Camera / Cellular / GNSS | **Experimental** | CAMSS RAW10 capture lives on `exp/sunshine-camera`; cellular data/voice and outdoor GNSS fixes are not enabled in default images. |

# Sunshine on Mi Pad 4 (Clover) · On-Demand Hardware Remote Desktop

> [English](#overview) | [简体中文](#简介)

## Overview

Optional on-demand [LizardByte/Sunshine](https://github.com/LizardByte/Sunshine) patch and launcher for **Xiaomi Mi Pad 4 (clover, Adreno 512 + Qualcomm Venus)**.

- **Zero background overhead**: installed as an on-demand CLI ([`clover-sunshine`](../../rootfs/usr/local/bin/clover-sunshine)) with **no permanent systemd service**, keeping headless SSH / bot workloads completely idle when remote desktop is not needed.
- **Hardware-accelerated pipeline**:
  - `wlr-screencopy` capture pool + frame pacing (`sunshine-clover-a512-wlr.patch`, applied on top of upstream Sunshine commit `a0d3de9ba0a7849af1fb71724fedf64c05498c44`).
  - Uses the system patched Qualcomm Venus VA-API driver (`/usr/lib/aarch64-linux-gnu/dri/msm_drv_video.so`, built by [`packages/qcom-va-driver/`](../qcom-va-driver/)) with direct WC DMA-BUF import and full-resolution CBR QP cap (`CLOVER_VENUS_MAX_QP=30` for H.264, `34` for HEVC).
  - Verified on physical hardware at `1280×800@60fps` (18 Mbps H.264) over USB Ethernet (`172.16.42.1`): ~7 ms network latency, 0.00% network drops, crisp motion without P-frame macroblocking.

### Usage on the Tablet

```bash
# Start Sunshine on demand (default: H.264 hardware VA-API, max QP=30)
sudo clover-sunshine start

# Or start with optional HEVC VA-API (max QP=34)
sudo clover-sunshine start hevc

# Override CBR max QP if desired
sudo CLOVER_VENUS_MAX_QP=28 clover-sunshine start h264

# Check running state / tail logs / stop cleanly
clover-sunshine status
clover-sunshine logs
sudo clover-sunshine stop
```

Connect from a Moonlight client on the same network (or over USB Ethernet `172.16.42.1`). Initial web UI credentials are generated on first start in `/opt/clover-sunshine/admin.pass` (user `clover`, port `47990`).

### Applying the Patch Upstream

```bash
git clone --recursive https://github.com/LizardByte/Sunshine.git
cd Sunshine
git checkout a0d3de9ba0a7849af1fb71724fedf64c05498c44
git apply /path/to/packages/sunshine/sunshine-clover-a512-wlr.patch
```

Install the built ARM64 bundle under `/opt/clover-sunshine/root/` (or standard `/usr/bin/sunshine` in `PATH`) and invoke via `clover-sunshine`.

---

## 简介

面向 **小米平板 4（clover，Adreno 512 + 高通 Venus）** 的按需远程桌面补丁与启动脚本。

- **平时零后台占用**：不安装常驻 `systemd` 服务，通过命令行 [`clover-sunshine`](../../rootfs/usr/local/bin/clover-sunshine) 按需启停，不影响平时 SSH 挂机与后台服务。
- **全硬件编码链路**：
  - [`sunshine-clover-a512-wlr.patch`](sunshine-clover-a512-wlr.patch)（基于上游 Sunshine `a0d3de9ba0a7849af1fb71724fedf64c05498c44`）提供 `wlr-screencopy` 缓冲池与帧率步调控制。
  - 直接调用系统 `/usr/lib/aarch64-linux-gnu/dri/msm_drv_video.so`（见 [`packages/qcom-va-driver/`](../qcom-va-driver/)），启用 Venus WC 直通输入与全分辨率 CBR 最大 QP 限制（H.264 默认 `30`，HEVC 默认 `34`）。
  - 实机经 USB 网卡（`172.16.42.1`）实测 `1280×800@60fps 18 Mbps H.264` 稳定运行近 20 分钟：延迟 ~7 ms、丢包 0.00%、动态画面清晰无马赛克。

### 平板端使用方式

```bash
sudo clover-sunshine start        # 按需启动（默认 H.264 硬编）
sudo clover-sunshine start hevc   # 可选 HEVC 硬编
clover-sunshine status            # 查看状态与 Web UI 地址
clover-sunshine logs              # 查看日志
sudo clover-sunshine stop         # 用完关闭，零后台残留
```

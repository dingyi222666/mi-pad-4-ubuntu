# 小米平板 4（clover）Ubuntu 24.04 ARM64 主线移植

<p align="center">
  <a href="README.md">English</a> | <strong>简体中文</strong>
</p>

面向 **小米平板 4（8 英寸 LTE 版）**（`xiaomi,clover-lte`，骁龙 660 / SDM660，Adreno 512，京东方 BOE NT51021 `1200×1920` 屏幕）的原生主线 Linux（`7.2.15-sdm660-clover`）+ **Ubuntu 24.04 ARM64** 移植工程。

> **机型说明：** 本仓库面向并实机验证于 **8 英寸 LTE 版**（`xiaomi,clover-lte`，BOE NT51021 面板）。*不直接适用于 Mi Pad 4 Plus 或 8 英寸 Wi-Fi 版（需调整板级 DTS 与面板驱动）。*

## 核心特性

- **纯驱动 / 上游补丁架构**：硬件适配全部沉淀在主线内核补丁、板级 DTSI、Mesa 补丁与 VA-API 驱动补丁中，不包含自定义轮询守护进程，不依赖旧镜像打补丁，也不常驻任何远程推流后台服务。
- **Adreno 512 Freedreno 双栈图形修复（全程硬件加速）**：
  - **2D Blit 硬件修复（Mesa MR !45483）**：将 A512 失效的 `CP_BLIT(BLIT_OP_COPY)` 替换为等比 `BLIT_OP_SCALE`，同时集成在 Ubuntu 系统 Mesa `25.2.8+clover1`（回移植）与 Nix 桌面 Mesa `26.3.1`（上游 MR !45483）中。实机通过 56/56 纹理/帧缓冲拷贝与 4/4 缓冲拷贝测试，彻底移除 `FD_MESA_DEBUG=noblit`。
  - **Chrome 小图标 / 工具栏 SVG 渲染修复**：在 [`clover-chrome`](rootfs/usr/local/bin/clover-chrome) 中启用 `FD_MESA_DEBUG=sysmem`，规避 Freedreno A5xx GMEM 深度/模板分块恢复缺陷导致的偶发实心黑块/图标错乱，同时完整保留 FD512 GPU 光栅化、合成、WebGL2、VA-API 硬件解码及 MR !45483 2D 硬件 Blit。
- **高通 Venus 硬件编解码（`qcom-va-driver`）**：
  - 集成内核 Venus HFI3 编码与 SDM660 共享时钟电源管理修复，以及 [`qcom-va-driver-clover-venus-direct-qp.patch`](packages/qcom-va-driver/qcom-va-driver-clover-venus-direct-qp.patch)（WC DMA-BUF 直通输入、全分辨率 CBR 最大 QP 限制、可选 HEVC 编码）。
- **桌面体验与无头挂机兼顾**：
  - **桌面环境**：默认 Hyprland + HyprYou（Material You 风格，横屏 `200%` 缩放），内置 Labwc 作为回退桌面。
  - **按需 Sunshine 远程桌面**：提供干净的 [`clover-sunshine`](rootfs/usr/local/bin/clover-sunshine) 命令行工具调用系统 Venus 硬编（经 USB 网卡实测 `1280×800@60fps 18 Mbps H.264` 稳定流畅无马赛克）；**无常驻 systemd 服务**，关闭后零资源占用。
  - **适合 SSH 挂机 / 跑 Bot**：仅公钥登录的 OpenSSH、USB RNDIS 网卡（`172.16.42.1/24`）、NetworkManager 默认关闭 Wi-Fi 省电、AppArmor enforcing、ARM64 Docker 与 1.5 GiB zstd ZRAM。

## 硬件适配状态

| 子系统 | 验证状态 | 说明 |
| --- | --- | --- |
| 显示与 GPU（Adreno 512） | **正常** | BOE 8 英寸 NT51021 DSI（`1200×1920`），Freedreno `FD512` GL/GLES 3.1，6 档 GPU `devfreq`（`19.2–588 MHz`），DPU DPMS 息屏唤醒已验证 |
| A512 2D Blit 与 Chrome | **已修复** | 双栈 Mesa MR !45483 + Chrome `sysmem` 修复；保留完整 GPU 合成 / 光栅化 / WebGL2 |
| 视频编解码（Venus V4L2 / VA-API） | **正常** | 1080p H.264 硬解 + H.264/HEVC 硬编（WC 直通 + 全分辨率 CBR QP 限制） |
| Wi-Fi（WCN3990 / `ath10k_snoc`） | **正常** | 2.4/5 GHz DHCP、VHT80，已关闭 NM Wi-Fi 省电（`wifi.powersave=2`）。*注：部分手机热点下固件可能出现周期性延迟抖动，低延迟串流建议使用 USB 网卡。* |
| USB 网卡（`usb0`） | **正常** | ConfigFS + `systemd-networkd` 声明式配置（`172.16.42.1/24`，`<1 ms` 延迟，适合 SSH 与远程） |
| 音频（TAS2557 + UCM2） | **正常** | 外放扬声器与麦克风通过 ALSA UCM2 + PipeWire 正常工作 |
| 传感器（Qualcomm SMGR IIO） | **正常** | 加速度计、陀螺仪、磁力计、光感（`qcom-smgr` + 补丁版 `iio-sensor-proxy`） |
| 充电与状态指示灯 | **正常** | PM660 充电、`inhibit-charge` 遥测、内核 LED 触发器 |
| CPU 调频（`qcom-cpufreq-hw` + CPRh） | **正常** | 完整 SDM660 OS 编程 OSM 动态调频（小核 `300–1843.2 MHz` / 大核 `300–2208.0 MHz`，`schedutil`，基于实机熔丝 open-loop 电压）+ 70 °C 温控自动降频 |
| 触摸屏（FT5406） | **可选** | 内含 10 点全帧驱动补丁；若屏幕触摸已物理损坏，构建内核时可传 `CLOVER_DISABLE_TOUCH=yes` 禁用 |
| 蓝牙 / 相机 / 蜂窝网络 | **部分 / 实验性** | 注入 `BD_ADDR` 后蓝牙 HCI 可用；CAMSS 相机实验代码保留在 `exp/sunshine-camera` 分支 |

完整硬件与回归记录见 [`docs/HARDWARE.md`](docs/HARDWARE.md)。

## 仓库目录结构

| 路径 | 作用 |
| --- | --- |
| [`config/versions.env`](config/versions.env) | 唯一版本真相源：所有上游源码版本、URL 与 SHA-256 校验值 |
| [`kernel/`](kernel/) | 主线 SDM660 内核驱动补丁（`series`）、板级 DTSI、Kconfig 片段与交叉编译脚本 |
| [`packages/`](packages/) | 独立构建各补丁用户态包（Ubuntu Mesa `.deb`、Nix HyprYou/Mesa `26.3.1`、Venus VA-API、Sunshine 补丁、`iio-sensor-proxy`、高通 Wi-Fi 辅助程序） |
| [`rootfs/`](rootfs/) | 声明式根文件系统覆盖层（`/etc`、ALSA UCM2、桌面启动脚本、`clover-chrome`、`clover-sunshine`、Labwc 回退） |
| [`boot/`](boot/) | 统一 BusyBox initramfs（同时支持 eMMC `userdata` 镜像与 microSD 启动）与 Android `boot.img` 打包工具 |
| [`scripts/`](scripts/) | 从零可复现构建流程（`01-fetch` → `05-build-bootimg`）、静态检查与 `git archive` 导出脚本 |
| [`assets/wallpapers/`](assets/wallpapers/) | 壁纸目录与第三方版权声明 |
| [`tests/`](tests/) | 硬件、A512 Blit、Chrome GPU/字形、Venus 编解码、音频、DPMS 与 Wi-Fi 自动化测试套件 |
| [`docs/`](docs/) | 架构设计、构建刷机流程、硬件适配状态与 Freedreno A512 Blit 技术文档 |

## 快速开始

### 1. 从零构建（Linux 或 WSL2 Ubuntu）

```bash
# 静态检查脚本语法、补丁表与仓库卫生规则
make check

# 拉取并校验所有上游源码与公开固件
make WORK=/path/to/clover-work fetch

# 交叉编译主线内核、DTB 与签名内核模块
make WORK=/path/to/clover-work kernel

# 构建双栈补丁 Mesa、HyprYou、Venus VA-API 与 Wi-Fi 辅助程序
make WORK=/path/to/clover-work packages

# 从零构建纯净 rootfs 镜像（ROOT_TARGET=emmc 或 sd）
sudo make WORK=/path/to/clover-work \
  ROOT_TARGET=emmc \
  SSH_PUBKEY=/path/to/id_ed25519.pub \
  LOCAL_FIRMWARE=/path/to/device-firmware \
  rootfs

# 生成严格配对内核与 rootfs UUID 的 Android boot.img
make WORK=/path/to/clover-work \
  ROOT_TARGET=emmc \
  ORIG_BOOT=/path/to/stock-boot.img \
  boot
```

> **可选：从 macOS 一键 `git archive` 同步到 Windows/WSL 构建机：**
> ```bash
> make export-wsl WIN_HOST=user@windows-host WIN_DEST='C:\clover-build\build-src'
> ```

### 2. 日常使用（SSH 挂 Bot + 按需远程桌面）

```bash
# 通过 USB 网卡连接 SSH（低延迟、不掉线，适合挂机运行服务/Bot）
ssh cloveradmin@172.16.42.1

# 仅在需要图形远程控制时手动启停 Sunshine（平时零后台占用）
sudo clover-sunshine start        # 启动 H.264 硬件 VA-API（默认最大 QP=30）
sudo clover-sunshine start hevc   # 启动可选 HEVC 硬件 VA-API（最大 QP=34）
clover-sunshine status            # 查看运行状态与 Web UI 地址
sudo clover-sunshine stop         # 用完停止
```

## 相关文档

- [构建、导出与安全刷机流程（BUILD.md）](docs/BUILD.md)
- [仓库架构与极简服务原则（ARCHITECTURE.md）](docs/ARCHITECTURE.md)
- [硬件适配状态清单（HARDWARE.md）](docs/HARDWARE.md)
- [Freedreno Adreno 512 2D Blit 修复技术说明（FREEDRENO-A512-BLIT.md）](docs/FREEDRENO-A512-BLIT.md)
- [按需 Sunshine 远程桌面说明（packages/sunshine/README.md）](packages/sunshine/README.md)

## 免责声明与致谢

- **刷机安全**：切勿格式化 `userdata` 或覆盖 `recovery`；每次新内核/镜像务必先使用 `fastboot boot` 临时内存引导验证无误后再刷入 `boot` 分区。
- 感谢上游社区：[sdm660-mainline/linux](https://github.com/sdm660-mainline/linux)、[GlassineOS/linux](https://github.com/GlassineOS/linux) 与 [SoMainline](https://github.com/SoMainline/linux)（SDM660 CPRh/OSM CPU 调频）、[Mesa](https://gitlab.freedesktop.org/mesa/mesa)、[radxa-pkg/qcom-va-driver](https://github.com/radxa-pkg/qcom-va-driver)、[Hyprland](https://hyprland.org/)、[HyprYou](https://github.com/koeqaife/hyprland-material-you) 与 [LizardByte/Sunshine](https://github.com/LizardByte/Sunshine)。
- 从官方系统提取的私有高通固件（modem/venus/音频/传感器等）**未包含**在本仓库中，需自行从设备提取后通过 `LOCAL_FIRMWARE` 传入。

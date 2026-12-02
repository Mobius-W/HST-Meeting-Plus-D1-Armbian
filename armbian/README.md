# Armbian 打包说明

本目录存放 RK3399-HST-D1 的 Armbian 板级定制。`userpatches/` 会被 CI 覆盖到 Armbian build framework，本地预检脚本在 `tools/`。

## 目录结构

```
armbian/
├── README.md                                   # 本文件
├── blobs/                                      # 板级二进制资源
└── userpatches/
    ├── config/boards/rk3399-hst-d1.csc          # 板级配置（BOARD_NAME / BOOT_FDT_FILE）
    ├── customize-image-host.sh                  # 打包期固化 43455 固件 + regdom=CN（host 侧 source）
    ├── kernel/archive/rockchip64-7.3/
    │   ├── 0001-misc-add-rk3399-drivers.patch   # ES7243 / hr8833 树外驱动注入
    │   ├── 0002-media-i2c-add-imx307.patch      # IMX307 sensor 驱动
    │   └── dt/rk3399-hst-d1.dts                 # 主 DTS（含 syscon-reboot-mode）
    └── u-boot/v2026.10/add-trust-ini.patch      # U-Boot trust 配置
```

## 构建基线

| 项 | 值 |
| --- | --- |
| 分支 / 发行版 | `edge` / `trixie`（Debian 13） |
| 内核 | `7.3.6-edge-rockchip64`，跟随 `branch:linux-7.3.y` |
| 引导 | mainline `binman-atf-mainline`，单个 `u-boot-rockchip.bin` |
| 构建框架 | GitHub Actions `ubuntu-24.04`，本地不需要交叉工具链 |

板级配置见 [`userpatches/config/boards/rk3399-hst-d1.csc`](userpatches/config/boards/rk3399-hst-d1.csc)。

## 关键约束

- **内核分支不要钉死 tag**：`tag:v7.3.3` 与 Armbian 自带 7.3 补丁集失配（RK3562 RGA2e、RK3588 HDMI-QP），CI #27 已实证失败。必须跟随 `branch:linux-7.3.y`。
- **edge 产物命名**：内核 deb 是 `linux-image-edge-rockchip64_*.deb`，不是 `linux-image-current-*`。CI 已针对这点加断言。
- **引导锚点**：镜像 LBA0 `55aa` / LBA64 `3b8cdcfc` / LBA16384 `d00dfeed`。锚点不对会假死，冷启动救不回。
- **改名遗留**：v25 镜像在 commit `107f8d9` 改名之前构建，镜像内仍是 `rk3399-mid`；后续 CI 重建已带新名。
- **5GHz 固化（2026-12-02 起）**：“换 43455 固件 + `options cfg80211 ieee80211_regdom=CN`”不再是刷机后手工步骤。Armbian `customize_image()` 在 chroot 前 source `customize-image-host.sh`（host 侧），把 cypress 7.45.234 覆盖到 `brcm/`，写国家码配置与指纹标记；CI 再从最终 img 的 rootfs（LBA32768 分区）用 `debugfs` 读回硬校验。源固件来自 rootfs 自带 `linux-firmware`，缺失即构建失败——不出半吊子镜像。

## 本地预检

在项目根目录执行：

```sh
bash tools/preflight-build.sh
```

预检覆盖内核补丁按顺序 apply、DTS 语法、板级配置一致性。完整流水线见 [`docs/armbian-构建流水线.md`](../docs/armbian-构建流水线.md)。

## 产物与验收

CI 产物名 `armbian-rk3399-hst-d1-<run_number>`，验收项包括 rootfs、DTB、内核配置、initramfs、模块与引导扇区字节校验。镜像 SHA256 与构建基线见 [v25 构建说明](../dist/v25-7.3-trixie/README-构建说明.md) 和根目录 [README](../README.md#构建校验)。

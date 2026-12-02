# 工具索引（RK3399-HST-D1）

本目录收录本板刷机、救援、DTB/镜像处理所需的工具。源码入库，平台相关二进制本地保留（见 `.gitignore`）。

## 刷机 / 救援（host 侧）

| 工具 | 路径 | 用途 |
|---|---|---|
| `rkdeveloptool` | `rkdeveloptool/`（源码 + 本机已编二进制） | MaskROM/Loader 下 `ld` / `db` / `wl 0` / `rd`，整盘写 Armbian 或原厂备份 |
| DDR loader | `../firmware/loader/rk3399_loader_v1.30.130.bin` | `db` 下到 SRAM 初始化 DDR/eMMC（LPDDR4，与 TTL 训练日志同版） |
| `debugfs` / `dumpe2fs` / `e2fsck` | `debugfs-macos/`（macOS 自编二进制） | ext4 镜像只读解包、块设备检查；挖原厂驱动/APK 用 |
| 刷机救援脚本 | `ci/` | 从 `rk3399-mid-backup/tools/ci/` 整合，含 `rescue-maskrom.sh` / `flash-linux.sh` / `extract-stock.py` / `ext4read.py` 等 |

**坐标纪律**：MaskROM 下 `wl 0` = 物理 LBA0；Loader 下 `wl 0` = 物理 LBA8192。整盘写前必须 `rkdeveloptool ld` 确认显示 `Maskrom`。

## 内核 / DTB 处理

| 工具 | 用途 |
|---|---|
| `mk-kernel-patch.py` / `mk-board-drivers-patch.py` | 从板上 patch 反推生成内核补丁 |
| `fdt.py` / `patch-dtb-micarray.py` | DTB 反编译、麦克风阵列节点注入 |
| `preflight-build.sh` | 本地编译前预检 |
| `absinfo.py` / `touchcap.py` | 声卡 / 触摸屏参数解析 |

## 安卓留底

- `../firmware/android-stock/system.img`（1.5 G，**本地硬链接，不入库**）：原厂 Android system 分区完整镜像，挖驱动/权限/固件时的原始依据。
- 其余分区（`boot` / `kernel` / `resource` / `uboot` / `trust` 等）已在 `firmware/android-stock/` 入库。
- 完整 eMMC 全盘备份（7.8 G）在 `/Users/wcg/Downloads/Armbian/RK3399/HST- D1/`，用于整盘回退。

# Armbian 构建流水线（云端）

> 用官方 `armbian/build` 源码在 GitHub Actions 上直接编出可用 Armbian 镜像，
> 引导链完全对齐 armbian 官方 rockpi-4b（mainline `binman-atf-mainline`）。
> 不 fork armbian/build，全部通过本仓库 `armbian/userpatches/` 注入。

## 构建基线

| 项 | 值 |
|---|---|
| 板级 | `rk3399-hst-d1`（家族 `rockchip64`） |
| 用户空间 / 发行版 | `RELEASE=trixie`（Debian 13） |
| 分支 | `BRANCH=edge` |
| 内核 | `KERNELBRANCH=branch:linux-7.3.y`（滚动 stable）；**不要钉死 `tag:v7.3.3`**——与 Armbian 自带 7.3 补丁集失配 |
| 构建类型 | `BUILD_MINIMAL=yes`（默认 CLI）/ `BUILD_DESKTOP=no` |
| 镜像 | `COMPRESS_OUTPUTIMAGE=img`；`KERNEL_CONFIGURE=no`、`SHARE_LOG=yes`、`EXPERT=yes` |

---

## 一、免 fork 注入的全部文件

`USERPATCHES_PATH` 默认 `${SRC}/userpatches`；CI 用 `rsync` 把 `os/userpatches` 与本仓库
`armbian/userpatches/` 铺到 `build/userpatches/`。优先级：`CONST_PATCH_ROOT_DIRS` 同收
`${USERPATCHES_PATH}/<type>` 与 `${SRC}/patch/<type>`，同名文件以 userpatches 为准。

| 文件 | 作用 | 消费方 |
|---|---|---|
| `armbian/userpatches/config/boards/rk3399-hst-d1.csc` | 板级配置 + 摄像头 kconfig hook；`source` 官方 radxa conf 定义引导链 | `config_source_board_file()`（`conf → wip → csc → eos → tvb`） |
| `armbian/userpatches/customize-image-host.sh` | 打包期固化 43455 固件覆盖 + `options cfg80211 ieee80211_regdom=CN` + 指纹标记 | `customize_image()` 在 chroot 前 source；host 侧写 `$SDCARD` |
| `armbian/userpatches/kernel/archive/rockchip64-7.3/0001-misc-add-rk3399-drivers.patch` | ES7243 / HR8833 树外驱动 | `PATCH_DIRS_TO_APPLY` → `lib/tools/patching.py` |
| `armbian/userpatches/kernel/archive/rockchip64-7.3/0002-media-i2c-add-imx307.patch` | IMX307 sensor 驱动 | 同上 |
| `armbian/userpatches/kernel/archive/rockchip64-7.3/dt/rk3399-hst-d1.dts` | 裸 DTS（`BOOT_FDT_FILE` 指向它） | `0000.patching_config.yaml` 的 `dts-directories: dt` + `auto-patch-dt-makefile` |

> `armbian/userpatches/u-boot/v2026.10/add-trust-ini.patch` 当前 mainline 不依赖，CI 在 Prepare
> 阶段显式 `rm` 掉；`armbian/blobs/stock-parm.bin` 与 `tools/mk-parm-variant.py` 也不参与当前构建。

### 打包期固化项：5GHz 固件 + 国家码（2026-12-02）

`customize-image-host.sh` 不是 `customize-image.sh`：后者在 `armbian/os/userpatches` 里已有官方版本，
直接覆盖会丢掉官方 apt 源清理逻辑。前者是被 `customize_image()` 直接 `source` 的 host 侧钩子：
`[[ -f $USERPATCHES_PATH/customize-image-host.sh ]] && source ...`，执行时 `$SDCARD` 已挂载、
包已装好、但还没进 chroot——正好用来在 rootfs 里落文件。

| 落盘路径 | 内容 | 依据 |
|---|---|---|
| `/lib/firmware/brcm/brcmfmac43455-sdio.bin` | copy 自 `/lib/firmware/cypress/cyfmac43455-sdio.bin`（7.45.234） | 7.45.69 不支持 CH36(5180MHz)，实测扫不到 |
| `/lib/firmware/brcm/brcmfmac43455-sdio.clm_blob` | 同上 | 与 bin 配套 |
| `/etc/modprobe.d/cfg80211.conf` | `options cfg80211 ieee80211_regdom=CN` | `CONFIG_CFG80211=m`，modprobe 配置生效 |
| `/etc/hst-d1-wifi-firmware.sha256` | 源固件 sha256 | 刷机后可核对版本 |

源文件缺失直接构建失败（不出半吊子镜像）。CI 侧两道校验：Prepare 阶段 `bash -n`；
最终 img 用 `losetup --offset $((32768*512))` 挂 p1 后 `debugfs` 读回 `cfg80211.conf`、
指纹标记，并 `stat` 固件大小 ≥100 KB。

---

## 二、U-Boot 选型与产物（mainline）

板级配置 `rk3399-hst-d1.csc` 只保留 `BOARD_*` / `KERNEL_TARGET` / `BOOTCONFIG` /
`BOOT_FDT_FILE` / `BOOT_SOC`，引导链由 `source radxa/rk3399-uboot.conf.sh` 提供：

```
BOOTCONFIG="rock-pi-4-rk3399_defconfig"        # 官方 rockpi-4b 同款，沿用其 U-Boot FDT
BOOT_SOC="rk3399"                              # 显式，见 §三
BOOT_FDT_FILE="rockchip/rk3399-hst-d1.dtb"     # 仅内核 DTB 换成板级
BOOT_SCENARIO="binman-atf-mainline"            # radxa conf 定义
BOOTBRANCH_BOARD="tag:v2026.10"  BOOTPATCHDIR="v2026.10"
DDR_BLOB="rk33/rk3399_ddr_933MHz_v1.30.bin"   # LPDDR4，与 TTL 训练日志同版
ATF: TF-A lts-v2.14.11, PLAT=rk3399 → bl31.elf 编进 FIT
UBOOT_TARGET_MAP="BL31=bl31.elf ROCKCHIP_TPL=...;;u-boot-rockchip.bin"
```

产物只有**单个 `u-boot-rockchip.bin`**（约 9 MiB），内部布局：

| 文件内偏移 | 内容 | 落盘 LBA |
|---|---|---|
| `0x000000` | IDB（DDR blob TPL + SPL，魔数 `3b8cdcfc`） | LBA64 |
| `0x7F8000` | FIT（TF-A bl31 + U-Boot proper + fdt，魔数 `d00dfeed`） | LBA16384 |

FIT 内含 mainline TF-A，不需要 vendor trust / bl30 / bl32，也不读 PARM / mtdparts；
不再产出 `uboot.img` / `trust.bin` / `idbloader.bin`（vendor only-blobs 三件套已废弃）。

---

## 三、构建期关键约束

- **BOOT_SOC**：必须在 csc 显式写 `BOOT_SOC="rk3399"`——BSD `expr` 对 `\+` 返回空、GNU `expr` 才推导得出，显式写消除实现差异，避免 ATF `PLAT=` 为空。
- **trust.ini 覆写**：覆写 `BOOTPATCHDIR` 会丢掉 `trust.ini`（旧 only-blobs 教训）；当前 mainline 已移除该依赖，CI 显式排除 `add-trust-ini.patch`。
- **DEFAULT_FDT_FILE 不能指向本板 DTB**：本板 DTB 由 `BOOT_FDT_FILE` 经 `armbianEnv.txt` 给内核加载，U-Boot 自身的 `DEFAULT_FDT_FILE` 由 radxa hook 同步设置，切勿单独改成 `rk3399-hst-d1.dtb` 导致 U-Boot FDT 加载失败。
- **CMD_BOOTI 需显式开**：ARM64 上 `LMB` / `CMD_BOOTI` 默认不开，而 boot.scr 结尾是 `booti`——旧路线用 `post_config_uboot_target` 在 `make olddefconfig` 前补；当前官方 rock-pi-4 defconfig 已自带。
- **userpatch 顺序**：多个内核补丁不能抢同一 Makefile 位置，必须按序 `git apply`；CI 有 preflight 步骤顺序 apply 全部补丁，失配立即失败。

---

## 四、引导路径（BOOTSTD）

- `BOOTSTD_BOOTCOMMAND default y if !DISTRO_DEFAULTS` ⇒ `bootcmd = bootflow scan`。
- `BOOTMETH_SCRIPT`（`default y if BOOTSTD_FULL`）只认 `boot/boot.scr`（`mkimage -T script`）。
- `boot/bootmeth_script.c` 会 `env_set` 出 `devtype` / `devnum` / `distro_bootpart` / `prefix`，供 `boot-rockchip64.cmd` 读取，无需 `distro_bootcmd`。
- rockchip64 不设 `BOOTFS_TYPE`，仅一个 rootfs 分区，`/boot` 在分区内部：

```
p1:/boot/boot.scr                       ← mkimage -T script
p1:/boot/armbianEnv.txt                 ← 含 fdtfile=rockchip/rk3399-hst-d1.dtb、rootdev=UUID=...
p1:/boot/dtb -> dtb-7.3.x               ← kernel-debs.sh 建符号链接
p1:/boot/dtb/rockchip/rk3399-hst-d1.dtb
```

本板不设 `SRC_EXTLINUX`，`rootdev=UUID=...` 沿用官方默认。

---

## 五、写盘坐标（mainline 物理 LBA）

对齐官方 rockpi-4b / WF7000A 实盘；`write_uboot_platform()` 交回 family 官方实现，
**不自定义坐标 hook**：

| LBA | 内容 | 校验锚点 |
|---|---|---|
| 0 | MBR 分区表，p1@32768 | `55aa` 签名 |
| 64 | `u-boot-rockchip.bin`（IDB：DDR TPL + SPL） | `3b8cdcfc` |
| 16384 | FIT（TF-A + U-Boot + fdt，含在首文件内） | `d00dfeed` |
| 8192 / 24576 | 保留为空（vendor LOADER / BL3X 位，必须全零） | — |

写入：`dd if=u-boot-rockchip.bin of=<img> bs=32k seek=1 conv=notrunc`（= LBA64，一次写一个文件）。
实刷用 MaskROM + `rk3399_loader_v1.30.130.bin`，按物理坐标整盘或仅写引导区；不要用 vendor
的 PARM / LOADER@8192 / BL3X@16384 分件坐标。

---

## 七、CI 结构（`.github/workflows/build-armbian.yml`）

| # | 步骤 | 要点 |
|---|---|---|
| 1 | Checkout | 本仓库 → `custom/`；`armbian/build@main` → `build/`；`armbian/os` → `os/` |
| 2 | Prepare userpatches | `rsync` 铺 `os/userpatches` + 本仓库 `armbian/userpatches`；排除 `add-trust-ini.patch` |
| 3 | Install requirements | `sudo ./compile.sh requirements` + `chown`（build 本身不能用 root 跑） |
| 4 | Preflight | 与构建同源的 `branch:linux-7.3.y` 内核源码上按序 `git apply` 全部 kernel userpatch，失配立即失败 |
| 5 | Build | `./compile.sh build BOARD=rk3399-hst-d1 BRANCH=edge RELEASE=trixie BUILD_MINIMAL=yes KERNELBRANCH=branch:linux-7.3.y COMPRESS_OUTPUTIMAGE=img EXPERT=yes` |
| 6 | Verify | 硬校验 deb 内只有 `u-boot-rockchip.bin`、无 vendor 三件套；镜像 LBA0 `55aa` / LBA64 `3b8cdcfc` / LBA16384 `d00dfeed`，FIT 含 TF-A；内核配置 `CONFIG_V4L_PLATFORM_DRIVERS=y` / `CONFIG_VIDEO_ROCKCHIP_ISP1=m` / `CONFIG_VIDEO_IMX307=m` 与对应 `.ko` 存在 |
| 7 | Boot layout report | 只读打印 FIT 偏移与落盘 LBA，供实刷对照 |
| 8 | Collect + upload | 镜像、deb、`boot-u-boot-rockchip.bin`、DTB；artifact 保留 30 天 |

<div align="center">

# HST Meeting Plus D1 Armbian

**RK3399 会议平板（HST Meeting Plus D1）从原厂 Android 到 Armbian 的完整移植方案**

[![CI](https://img.shields.io/github/actions/workflow/status/Mobius-W/HST-Meeting-Plus-D1-Armbian/build-armbian.yml?branch=main&style=flat-square)](https://github.com/Mobius-W/HST-Meeting-Plus-D1-Armbian/actions/workflows/build-armbian.yml)
![Device](https://img.shields.io/badge/Device-RK3399-0A84FF?style=flat-square)
![Kernel](https://img.shields.io/badge/Kernel-7.3.6--edge-5E5CE6?style=flat-square)
![Release](https://img.shields.io/badge/Release-trixie-30363D?style=flat-square)
![Boot](https://img.shields.io/badge/Boot-mainline%20binman--atf-2EA043?style=flat-square)
![Host](https://img.shields.io/badge/Host-macOS%20%2B%20Linux-30363D?style=flat-square)

[快速开始](#快速开始) · [硬件与状态](#硬件与状态) · [驱动与修复](#驱动与修复) · [刷机](#刷机) · [构建校验](#构建校验) · [安全边界](#安全边界) · [文档导航](#文档导航) · [致谢](#致谢)

</div>

---

本仓库提供板级 DTS、内核补丁、树外驱动、主机刷写脚本和经过 CI 校验的 Armbian 镜像。安装路径为原厂 Android → Loader/MaskROM → 整盘写入 Armbian，无需 SD 卡。

[下载最新镜像（CI #29）](https://github.com/Mobius-W/HST-Meeting-Plus-D1-Armbian/actions/runs/46159763948) · [刷机指南](docs/刷机指南.md) · [打包说明](armbian/README.md) · [硬件权威清单](docs/硬件清单-驱动状态-20261116.md)

> [!WARNING]
> 刷写会替换现有系统，必须先备份全盘镜像。整盘 `wl 0` 前必须确认 `rkdeveloptool ld` 显示 `Maskrom`——Loader 模式下 `wl 0` 写到物理 LBA 8192，会破坏原厂布局。

## 快速开始

1. 准备 `rkdeveloptool` 和 DDR loader（见 [刷机指南 §0](docs/刷机指南.md)）；镜像与 `SHA256SUMS` 从 CI #29 产物下载。
2. 彻底断电（带电池板要长按电源键 15 s 放电）→ 按住板载微动键 → 插 OTG 数据线 → 上电 → 保持 2~3 s 松开，进入 **Loader**（`0x2207:0x330c`）。
3. `rkdeveloptool rd 3` 进 **MaskROM**，确认 `ld` 显示 `Maskrom`。
4. `rkdeveloptool db <loader.bin>` 初始化 DDR → `rkdeveloptool wl 0 <解压后的 .img>` → `rkdeveloptool rd` 复位。
5. 拔 OTG、冷启，TTL 串口 `ttyS2,1500000 8N1` 抓启动日志；首次登录完成后按 [刷机指南 §7](docs/刷机指南.md) 验收声卡、网卡与摄像头。

> 必须是**解压后的 `.img`**。`rkdeveloptool` / `dd` / Win32DiskImager 都不认 `.img.xz`。

## 硬件与状态

| 部件 | 硬件 | 状态 |
| --- | --- | --- |
| SoC / GPU | RK3399，2×A72 + 4×A53，Mali-T860 MP4 | 6 核在线，官方 `rock-pi-4` defconfig |
| RAM / eMMC | 4 GB LPDDR4（2ch×2048 MB）/ 8 GB eMMC DG4008 | 丝印 + TTL 训练日志双证；**不是 DDR3** |
| 显示 / 触摸 | 11.6″ eDP 1920×1080@60 + miniHDMI 2.0；Goodix GT9271 | 双屏实测；HDMI 最大 1920×1080（依赖 sink EDID）；10 点触摸 20 s 零误触 |
| 音频 | ES7148 DAC + 2×ES7243 麦阵 + HT4832 耳机功放 | 录放全链路闭环；根因是 DTS 时钟 cell `0x56→0x59`，一个字节修好 |
| 摄像头 | Sony IMX307 @ i2c4 `0x1a` + rkisp1 | 稳定 30 fps；`-EPIPE` 靠 crop + sensor rebind 解决 |
| 网络 | AP6255 (BCM4345C0) Wi-Fi/BT + 千兆 RGMII | Wi-Fi 5G 已连（固件 7.45.234 + 国家码 CN）；有线 1 Gbps |
| 电源 / 散热 | RK808 PMIC + CW2015 电量计 + gpio-fan |  regulator 全 enabled；风扇 3000 rpm；电量计电压未补偿 |
| 氛围灯 | SN3732A ×3 @ i2c6 | 寄存器语义无手册，原厂 APK JNI 控制，逆向中 |
| 云台电机 | AT8833 双通道 H 桥（杭州中科微） | ioctl 在 7.3 内核可用；板级 AOUT 疑似短路，驱动已挂起 |

状态符号与逐项证据链见 [硬件权威清单](docs/硬件清单-驱动状态-20261116.md)。

## 驱动与修复

> [!IMPORTANT]
> 麦阵录音无声和喇叭/耳机播放无声是**同一个根因**：DTS 里 `mic-array clocks` 写成 `SCLK_I2S0_8CH`(0x56)，应为 `SCLK_I2S_8CH_OUT`(0x59)。改 1 字节 DTB 后全部解决，硬件全程完好。不要再往芯片损坏或 HAL 控件方向排查。

- **音频**：ES7148（纯 I2S，无 I²C）+ 2×ES7243；耳机 EN 由 `ht4832-en.service` 常驻拉高。详见 [音频架构结论](docs/音频架构-重新梳理-ES8316壳与Linux参考-20261119.md)。
- **摄像头**：IMX307 + rkisp1，需给 `isp:2` 与 resizer 设 crop，并做 sensor rebind。详见 [IMX307 根因](docs/camera/IMX307-EPIPE-根因-20261117.md)。
- **Wi-Fi**：v25 重刷会丢失 11-16 的优化，需重新覆盖 `cyfmac43455-sdio` 7.45.234 并持久化 `ieee80211_regdom=CN`，否则 5G 扫不到、2.4G 连上 62 s 被踢。
- **云台**：vendor ioctl `0x18/0x19/0x1a` 在 7.3 内核实测正常、`ocp=0`；v2.2 驱动（定位语义 + OCP 状态机）已交付但按要求挂起。详见 [云台文档](docs/云台-驱动定位语义v22与验收指南-20261122.md)。
- **`reboot loader`**：当前镜像**不生效**。Linux DTB 已补 `syscon-reboot-mode` 并实测加载（magic `0x5242C301`），但本板 U-Boot 是 mainline binman-atf 架构，只认 `BOOT_BROM_DOWNLOAD=0xEF08A53C` 才回下载模式——两套 magic 协议不通。要软进 Loader 需改 U-Boot，暂用物理按键。

## 刷机

动手前必读 [刷机指南](docs/刷机指南.md)。关键事实：

- 板载微动按钮 = **Reset**，长按上电进 **Loader**，不是 MaskROM。
- Loader → MaskROM 用 `rkdeveloptool rd 3`；无参数 `rd` 回正常启动。
- 带电池，只拔适配器不彻底；彻底断电要拔电池排线或长按电源键 15 s 放电。
- `rk3399_loader_v1.30.130.bin`（454,990 B）可由 Rockchip `rkbin` 重建，见 [loader 索引](firmware/loader/) 与 [重建 workflow](firmware/loader/build-rk3399-loader.yml)。同 SoC 的 loader 通用，它只初始化 DDR 和 USB。

```bash
rkdeveloptool ld                    # 确认 Maskrom
rkdeveloptool db firmware/loader/rk3399_loader_v1.30.130.bin
rkdeveloptool wl 0 <解压后的.img>
rkdeveloptool rd
```

回退原厂：全盘镜像 7.2 GB 超出 GitHub 单文件上限，本地路径与校验和见 [`firmware/android-stock/`](firmware/android-stock/)。

## 构建校验

基线为 `trixie / edge / 7.3.6 / minimal`，mainline 引导链（IDB + FIT/TF-A）。内核跟随 `branch:linux-7.3.y` 滚动分支——不要钉死 `tag:v7.3.3`，会与 Armbian 自带 7.3 补丁集失配（RK3562 RGA2e、RK3588 HDMI-QP），CI #27 已实证失败。CI 会预检补丁顺序、校验引导锚点（LBA0 `55aa` / LBA64 `3b8cdcfc` / LBA16384 `d00dfeed`）后才收集产物。

2026-11-28 基线：[CI #29](https://github.com/Mobius-W/HST-Meeting-Plus-D1-Armbian/actions/runs/46159763948)（id `46159763948`，commit `dfe17be`）成功。镜像 SHA256：

```
f5f45b235a960aab05367d972d9f408a08598171fd8c5e3e276e3c45d6a9d908  Armbian-unofficial_26.11.0-trunk_Rk3399-mid_trixie_edge_7.3.6_minimal.img
```

> [!NOTE]
> 该镜像在设备改名 `RK3399-HST-D1` **之前**构建（commit `dfe17be`），镜像内 hostname、声卡名、deb 名、DTB 名仍是 `rk3399-mid`。源码、配置、CI 已全部改为新名（commit `107f8d9`），下次 CI 重建才带新名。文件名是历史产物标识，不可改写。

<details>
<summary><b>本地预检与产物说明</b></summary>

```sh
bash tools/preflight-build.sh
```

产物清单、与 v24 的差异、内核 deb 命名见 [v25 构建说明](dist/v25-7.3-trixie/README-构建说明.md)；构建流水线见 [armbian 构建流水线](docs/armbian-构建流水线.md)。

</details>

## 安全边界

保持原厂分区表与 boot0 硬件分区不变。只写从 CI 产物解压出的 `.img` 并核对 SHA256；不要重建签名链、烧写 eFuse，或写 eMMC 硬件 `boot0`/`boot1`/`boot2`。整盘写入前确认设备处于 MaskROM，Loader 下写盘坐标系不同。仓库不存任何明文口令。

## 文档导航

本仓库按时间线产生大量取证文档，其中部分结论**后来被推翻**。按文件日期顺序读会被作废结论误导。

→ [文档导航：从取证弯路到最终结论](docs/文档导航-从取证弯路到最终结论.md)

| 主题 | 入口 |
| --- | --- |
| 硬件权威清单（逐器件实测证据） | [硬件清单-驱动状态](docs/硬件清单-驱动状态-20261116.md) |
| 从原厂 Android 到当前的完整适配过程 | [适配过程](docs/适配过程.md) |
| 刷机命令与失败处理 | [刷机指南](docs/刷机指南.md) |
| 芯片手册 / 硬件原始事实 / 一手资料 | [开发资料索引](docs/开发资料/README.md) |
| 产品规划（数字人 Agent / PRD / Bot 体系） | [下一步开发规划](docs/下一步开发规划-数字人Agent-20261125.md) · [产品需求规格](docs/产品需求规格-20261125.md) |

## 致谢

[Armbian build](https://github.com/armbian/build)、[Armbian os](https://github.com/armbian/os)、[rockchip-linux/rkbin](https://github.com/rockchip-linux/rkbin)，以及 Linux rockchip / rkisp1 / brcmfmac 驱动社区。

## 支持作者

本 README 内容均由作者的 AI 助手完成。如果这个项目帮到了你，可以通过下方二维码支持作者。

[![微信收款码](docs/assets/微信收款码-纯二维码.png)](docs/支持作者.md)

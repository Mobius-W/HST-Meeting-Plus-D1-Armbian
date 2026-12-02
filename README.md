<div align="center">

# HST Meeting Plus D1 Armbian

**给 RK3399 会议平板刷上 Armbian：从原厂 Android 到 Debian trixie 的完整方案**

[![CI](https://img.shields.io/github/actions/workflow/status/Mobius-W/HST-Meeting-Plus-D1-Armbian/build-armbian.yml?branch=main&style=flat-square)](https://github.com/Mobius-W/HST-Meeting-Plus-D1-Armbian/actions/workflows/build-armbian.yml)
![Device](https://img.shields.io/badge/Device-RK3399-0A84FF?style=flat-square)
![Kernel](https://img.shields.io/badge/Kernel-7.3.6--edge-5E5CE6?style=flat-square)
![Release](https://img.shields.io/badge/Release-trixie-30363D?style=flat-square)
![Boot](https://img.shields.io/badge/Boot-mainline-2EA043?style=flat-square)

[下载镜像](#下载镜像) · [刷机](#刷机) · [刷完验收](#刷完验收) · [支持情况](#支持情况) · [常见问题](#常见问题) · [进阶](#进阶)

</div>

---

> [!IMPORTANT]
> **先确认你的板子。** 本项目只适用于 **RK3399 HST Meeting Plus D1 会议平板**（4 GB LPDDR4 + 8 GB eMMC + 11.6″ eDP 屏 + 带电池）。
> 同为 RK3399 的 **WF7000A 等其它板子不适用**——SoC 相同不代表显示/启动链相同，刷进去点不亮。不确定就先看 [硬件识别](#先确认板子)。

## 一分钟了解

本仓库提供经过 CI 校验的 Armbian 镜像，以及配套的板级 DTS、内核补丁和刷机工具。安装路径是 **原厂 Android → MaskROM → 整盘写入 Armbian**，不需要 SD 卡。

整个过程约 20 分钟，需要的只有：一台电脑、一根 **OTG 数据线**、`rkdeveloptool` 和镜像文件。

## 先确认板子

对上这几条再往下刷：

- SoC 为 RK3399，内存 4 GB、eMMC 8 GB
- 11.6″ eDP 屏（1920×1080），带电池，板载微动按键
- 拆机丝印或原厂系统里能看到 HST Meeting Plus D1 相关标识

更细的硬件证据（含逐器件实测）见 [硬件权威清单](docs/硬件清单-驱动状态-20261116.md)。

## 下载镜像

当前镜像来自 [CI #29](https://github.com/Mobius-W/HST-Meeting-Plus-D1-Armbian/actions/runs/46159763948)（commit `dfe17be`），点进 run 页面底部 **Artifacts** 下载。

| 文件 | 说明 |
| --- | --- |
| `Armbian-unofficial_..._trixie_edge_7.3.6_minimal.img` | 完整系统，整盘写入用 |
| `SHA256SUMS` | 校验用，务必核对后再刷 |

```
f5f45b235a960aab05367d972d9f408a08598171fd8c5e3e276e3c45d6a9d908  Armbian-unofficial_26.11.0-trunk_Rk3399-mid_trixie_edge_7.3.6_minimal.img
```

> [!NOTE]
> 镜像是改名前构建的，所以文件名和刷好后的 hostname 仍是 `rk3399-mid`。源码/配置/CI 已统一改名 `RK3399-HST-D1`，属正常现象，不影响使用。历史产物名不能改写。

## 刷机

完整命令与失败处理见 [刷机指南](docs/刷机指南.md)。下面是最简路径。

**前置准备**

| 你需要 | 注意 |
| --- | --- |
| `rkdeveloptool` | 编译方法见 [刷机指南 §0](docs/刷机指南.md) |
| DDR loader | `firmware/loader/rk3399_loader_v1.30.130.bin`，同 SoC 通用，只初始化 DDR 和 USB |
| **OTG 数据线** | ⚠️ 必须能传数据，**充电线不行**（`ld` 会看不到设备） |
| 解压后的 `.img` | ⚠️ 不能拿 `.img.xz` 直接写，`rkdeveloptool`/`dd`/Win32DiskImager 都不认 |

**步骤**

1. **备份全盘**（可回退）。原厂镜像超出 GitHub 单文件上限，本地路径与校验和见 [`firmware/android-stock/`](firmware/android-stock/)。
2. **彻底断电**：带电池板要拔电池排线或长按电源键 15 s 放电。
3. **进下载模式**：OTG 数据线先插到电脑**下载口**（不是充电口）→ 短接 `EMMC_CLKO → GND`（或把 AD_KEY 焊盘对 GND 短接）→ 上电 2~3 s → 松开。`ld` 应显示 `Maskrom` 或 `Loader`。
4. **确认模式**：`rkdeveloptool ld` 必须显示 `Maskrom`；若显示 `Loader`，执行 `rd 3` 退回 MaskROM 并再 `ld` 确认。
5. **写盘**：

```bash
rkdeveloptool db firmware/loader/rk3399_loader_v1.30.130.bin   # 初始化 DDR
rkdeveloptool wl 0 <解压后的.img>                              # 整盘写入（必须已确认 Maskrom）
rkdeveloptool rd                                               # 复位
```

6. **冷启动验收**：拔 OTG、重新上电。TTL 串口 `ttyS2,1500000 8N1` 抓启动日志——**串口才是判据**，网口灯亮、HDMI 黑屏都不代表系统起没起来。

> [!WARNING]
> **这块板按键进不了 Loader——不要用"按住微动键上电"的通用方法。**
> 板载微动键是 AD_KEY（分压按键），按住产生的是分压值而非低电平；而 BootROM 因 eMMC LBA64 有有效 IDB，不会 fallback 到 USB。11-14 已实测：按住微动键冷启、长轮询 120 分钟均无 `0x2207`。必须短接 `EMMC_CLKO → GND` 屏蔽 eMMC 引导（或 AD_KEY 焊盘直接对 GND）；短接点的电气辨识方法见 [刷机指南 §1](docs/刷机指南.md)。

> [!WARNING]
> **新手最容易踩的 4 个坑**
> 1. 用 `.img.xz` 直接写 → 引导读不到 → 假死。先解压。
> 2. 在 **Loader** 模式下 `wl 0` → 写到物理 LBA 8192，破坏原厂布局。必须 `ld` 显示 `Maskrom`。
> 3. 充电线 / 插错口 → 电脑看不到 `0x2207` 设备。换数据线、换下载口。
> 4. 按住微动键以为能进 Loader → 等再久也不会枚举。按上面的短接法。

## 刷完验收

SSH 进板后逐条确认（默认账号 root；仓库不存明文口令）：

- `uname -r` → `7.3.6-edge-rockchip64`
- `cat /proc/asound/cards` → 声卡识别
- `ls /dev/video*` → 摄像头节点
- `systemctl --failed` → 应为空
- WiFi 2.4G / 5G 均正常扫描并连接；`cat /etc/modprobe.d/cfg80211.conf` 应含 `ieee80211_regdom=CN`

> [!NOTE]
> 刷机后**不需要**做任何额外驱动修复，声卡、摄像头、WiFi 开箱即用。5GHz 固件与 CN 国家码已在打包期固化（v27.02 及更早的旧镜像仍需手工补，见 [进阶](#进阶)）。

## 支持情况

| 部件 | 规格 | 刷机后状态 |
| --- | --- | --- |
| SoC / 内存 / 存储 | RK3399 / 4 GB LPDDR4 / 8 GB eMMC | 6 核在线，官方 `rock-pi-4` defconfig |
| 显示 / 触摸 | 11.6″ eDP 1920×1080 + miniHDMI；GT9271 | 双屏可用；10 点触摸 |
| 音频 | ES7148 DAC + 2×ES7243 麦阵 + HT4832 耳机功放 | 录放正常 |
| 摄像头 | Sony IMX307 + rkisp1 | 稳定 30 fps |
| 网络 | AP6255 WiFi/BT + 千兆 RGMII | 开箱可用；5GHz 固件 + CN 国家码已固化进镜像，CH36 可用 |
| 电源 / 散热 | RK808 PMIC + CW2015 电量计 + gpio-fan | 风扇正常；电量计电压未补偿 |
| 氛围灯 | SN3732A ×3 | 寄存器语义无手册，逆向中 |
| 云台电机 | AT8833 双通道 H 桥 | ioctl 可用；板级疑似短路，驱动已挂起 |

状态符号与逐项实测证据见 [硬件权威清单](docs/硬件清单-驱动状态-20261116.md)。

## 常见问题

| 现象 | 原因 / 处理 |
| --- | --- |
| `rkdeveloptool ld` 看不到设备 | 大多是没进下载模式：按键进不了，必须短接 `EMMC_CLKO→GND`；也可能是数据线/接口不对 |
| 刷完 HDMI 黑屏 | 先接 eDP 屏；判断系统是否起来请用 TTL 串口，别只看 HDMI |
| 刷完 WiFi 连不上 5G | 新镜像已固化固件与 CN 国家码；旧镜像（≤v27.02）见 [进阶](#进阶) 手工补 |
| `reboot loader` 不进 Loader | 当前镜像不支持软进；物理按键同样无效，请用短接法（详见 [刷机](#刷机)） |
| 网口灯亮但 SSH 不通 | link 灯亮 ≠ 内核跑起来，串口看启动日志 |
| 刷错了 / 想回原厂 | 用整盘 backup 在 MaskROM 下写回，见 [刷机指南 §6](docs/刷机指南.md) |

## 进阶

<details>
<summary><b>5GHz Wi-Fi：固件与国家码已在打包期固化</b></summary>

**2026-12-02 起的镜像不需要再手工修 5G。** 以前刷完机要 SSH 进去做两步（换固件 + 写国家码），原因是镜像自带的 7.45.69 固件不支持 **CH36（5180 MHz）**，且国家码回落。现在这两步在 Armbian 构建阶段完成，CI 会从最终镜像里读回校验：

```bash
# 刷机后可核对（应看到 regdom=CN 与固件指纹）
cat /etc/modprobe.d/cfg80211.conf
cat /etc/hst-d1-wifi-firmware.sha256
```

底层做法：把系统自带的 `cypress/cyfmac43455-sdio.bin`（7.45.234）覆盖到 `brcm/`，并写 `options cfg80211 ieee80211_regdom=CN`。`CONFIG_CFG80211=m`，所以 modprobe 配置确实生效。

**如果刷的是旧镜像（v27.02 及之前）**，仍可在板上手工补同样的两步：

```bash
cp /lib/firmware/cypress/cyfmac43455-sdio.bin     /lib/firmware/brcm/brcmfmac43455-sdio.bin
cp /lib/firmware/cypress/cyfmac43455-sdio.clm_blob /lib/firmware/brcm/brcmfmac43455-sdio.clm_blob
echo "options cfg80211 ieee80211_regdom=CN" > /etc/modprobe.d/cfg80211.conf

systemctl stop netplan-wpa-wlan0.service
modprobe -r brcmfmac_cyw brcmfmac
modprobe brcmfmac
systemctl start netplan-wpa-wlan0.service
```

验证：`wpa_cli -i wlan0 status | grep wpa_state` 应为 `COMPLETED`；`iw reg get` 应显示 `country CN`。

</details>

<details>
<summary><b>自己构建 / 校验镜像</b></summary>

基线为 `trixie / edge / 7.3.6 / minimal`，mainline 引导链（IDB + FIT/TF-A）。内核跟随 `branch:linux-7.3.y` 滚动分支，不要钉死 `tag:v7.3.3`（与 Armbian 7.3 补丁集失配，CI #27 已实证失败）。CI 预检通过后才收集产物，并校验引导锚点：LBA0 `55aa` / LBA64 `3b8cdcfc` / LBA16384 `d00dfeed`。

本地预检：`bash tools/preflight-build.sh`。产物清单与内核 deb 命名见 [v25 构建说明](dist/v25-7.3-trixie/README-构建说明.md)，流水线见 [armbian 构建流水线](docs/armbian-构建流水线.md) 与 [打包说明](armbian/README.md)。

</details>

<details>
<summary><b>驱动根因与取证记录</b></summary>

以下都是开发期已解决的问题，刷机包里已修好，普通用户无需处理：

- **音频**：麦阵/喇叭无声根因是 DTS 时钟 cell `0x56→0x59`，改 1 字节解决，硬件完好。[音频架构结论](docs/音频架构-重新梳理-ES8316壳与Linux参考-20261119.md)
- **摄像头**：IMX307 `-EPIPE` 靠 crop + sensor rebind 解决。[根因文档](docs/camera/IMX307-EPIPE-根因-20261117.md)
- **云台**：vendor ioctl `0x18/0x19/0x1a` 在 7.3 内核实测正常，v2.2 驱动按要求挂起。[云台文档](docs/云台-驱动定位语义v22与验收指南-20261122.md)
- **`reboot loader` 不进 Loader**：Linux DTB 的 `syscon-reboot-mode` 写标准 magic `0x5242C301`，但本板 U-Boot 是 mainline binman-atf 架构，只认 `BOOT_BROM_DOWNLOAD=0xEF08A53C`，两套协议不通。软进需改 U-Boot。注意这与物理按键进 Loader 是两条独立路径——按键属 BootROM 阶段、在 Linux 之前，不受此节点影响；但本板按键同样无效（AD_KEY 分压 + eMMC 有效 IDB），进下载模式只能用短接法。

</details>

<details>
<summary><b>文档索引</b></summary>

| 主题 | 入口 |
| --- | --- |
| 板级文档索引 | [文档导航](docs/文档导航-从取证弯路到最终结论.md) |
| 芯片手册 / 硬件原始事实 / 一手资料 | [开发资料索引](docs/开发资料/README.md) |

</details>

## 致谢

[Armbian build](https://github.com/armbian/build)、[Armbian os](https://github.com/armbian/os)、[rockchip-linux/rkbin](https://github.com/rockchip-linux/rkbin)，以及 Linux rockchip / rkisp1 / brcmfmac 驱动社区。

## 支持作者

本 README 内容均由作者的 AI 助手完成。如果这个项目帮到了你，可以通过下方二维码支持作者。

[![微信收款码](docs/assets/微信收款码-纯二维码.png)](docs/支持作者.md)

#!/usr/bin/env bash
# RK3399-HST-D1 - 在镜像打包阶段固化 AP6255 / BCM43455 的 5GHz 修复。
#
# 由 armbian/build 的 customize_image() 在 host 侧 source：
#   lib/functions/rootfs/customize.sh
#     [[ -f $USERPATCHES_PATH/customize-image-host.sh ]] && source ...
# 此刻 $SDCARD 指向已装好包的 rootfs 挂载点，还没进 chroot。
#
# 为什么要有这一步（2026-12-02 回溯）：
#   v27.02 镜像里 /lib/firmware/brcm/brcmfmac43455-sdio.bin 被刷回 7.45.69，
#   该版本不支持 CH36(5180MHz)；同时 /etc/modprobe.d/cfg80211.conf 丢失，
#   国家码回落到非 CN。结果是 5GHz 扫不到 / 连不上。
#   之前每次刷机后手工 cp + echo 修复；这里把两步前移到构建期，开箱即用。
#
# 依据：
#   - CONFIG_CFG80211=m（Armbian linux-rockchip64-edge.config），
#     所以 modprobe.d 的 "options cfg80211 ..." 确实会被 modprobe 读取。
#   - 源固件取系统自带的 cypress/cyfmac43455-sdio.bin（7.45.234），
#     与手工修复命令完全同一份，不额外往仓库塞二进制。
#
# ★ 本文件是被 source 的，绝不能 set -e / set -u：会污染整个构建 shell。
#   所有失败走下面的 return 1 + exit_with_error 路径。

hst_d1_pin_wifi() {
	local tag="hst-d1-wifi"
	local src_dir="$SDCARD/lib/firmware/cypress"
	local dst_dir="$SDCARD/lib/firmware/brcm"
	local conf="$SDCARD/etc/modprobe.d/cfg80211.conf"
	local marker="$SDCARD/etc/hst-d1-wifi-firmware.sha256"
	local src_bin="$src_dir/cyfmac43455-sdio.bin"
	local src_blob="$src_dir/cyfmac43455-sdio.clm_blob"
	local dst_bin="$dst_dir/brcmfmac43455-sdio.bin"
	local dst_blob="$dst_dir/brcmfmac43455-sdio.clm_blob"

	if [[ -z "${SDCARD:-}" || ! -d "${SDCARD:-/nonexistent}/lib/firmware" ]]; then
		echo "[$tag] FATAL: \$SDCARD 未就绪，无法在打包期固化无线固件" >&2
		return 1
	fi

	# 硬断言：宁可构建失败，也不要出一个刷完 5G 又连不上的镜像。
	local f
	for f in "$src_bin" "$src_blob"; do
		if [[ ! -s "$f" ]]; then
			echo "[$tag] FATAL: 源固件缺失或为空: $f" >&2
			echo "[$tag] $src_dir 下现有文件：" >&2
			ls -1 "$src_dir" 2>/dev/null | head -20 >&2 || true
			return 1
		fi
	done

	install -d -m 755 "$dst_dir" "$SDCARD/etc/modprobe.d"
	install -m 644 "$src_bin"  "$dst_bin"
	install -m 644 "$src_blob" "$dst_blob"
	printf 'options cfg80211 ieee80211_regdom=CN\n' > "$conf"
	chmod 644 "$conf"

	# 留一份指纹，刷机后可直接核对镜像里到底是哪个版本的固件。
	{
		echo "# Generated at image build time by armbian/userpatches/customize-image-host.sh"
		echo "# Source: /lib/firmware/cypress/cyfmac43455-sdio.{bin,clm_blob}"
		sha256sum "$src_bin" "$src_blob" | sed "s|${SDCARD}||g"
	} > "$marker"
	chmod 644 "$marker"

	echo "[$tag] brcmfmac43455-sdio.bin  <= cypress 7.45.234  sha256=$(sha256sum "$src_bin" | cut -c1-16)..."
	echo "[$tag] brcmfmac43455-sdio.clm_blob <= cypress  sha256=$(sha256sum "$src_blob" | cut -c1-16)..."
	echo "[$tag] $(cat "$conf")"
	echo "[$tag] marker => /etc/hst-d1-wifi-firmware.sha256"
}

if ! hst_d1_pin_wifi; then
	if declare -F exit_with_error >/dev/null 2>&1; then
		exit_with_error "RK3399-HST-D1 WiFi 固件/国家码打包期固化失败"
	else
		exit 1
	fi
fi
unset -f hst_d1_pin_wifi

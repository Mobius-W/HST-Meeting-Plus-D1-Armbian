#!/usr/bin/env bash
# 无串口判定：16 MiB 引导区实验上电后，靠 USB 枚举 / adb / 网络 判定引导链走向
# 用法: probe-boot-result.sh [观察秒数=90]
set -uo pipefail
SECS="${1:-90}"
N=$((SECS/3))
MAC=24:97:ed:0b:59:71
IP=10.26.88.129
OUT=/tmp/rk-probe-$(date +%H%M%S).log
PROJ="$(cd "$(dirname "$0")/../.." && pwd)"
RK="$PROJ/tools/rkdeveloptool/rkdeveloptool"

# 用 rkdeveloptool ld 只读探测 USB 上的 Rockchip 设备（不下载、不复位）
# 0x330c = MaskROM / 0x310d = Loader / 空 = 设备已正常引导走
usb_state() {
  "$RK" ld 2>/dev/null | grep -oE 'Pid=0x[0-9a-f]+' | head -1 | sed 's/Pid=0x//'
}
adb_state() { adb devices 2>/dev/null | grep -c 'device$'; }
ping_state() { ping -c 1 -W 400 "$IP" 2>/dev/null | grep -c '1 packets received'; }
arp_state()  { arp -an 2>/dev/null | grep -i "$MAC" | head -1; }

echo "观察 ${SECS}s；MAC=$MAC  旧IP=$IP" | tee "$OUT"
echo "时刻     USB-PID   adb  ping  arp(板子MAC)" | tee -a "$OUT"

MASKROM=0 ANDROID=0 NET=0
for i in $(seq 1 "$N"); do
  U=$(usb_state); A=$(adb_state); P=$(ping_state); R=$(arp_state)
  printf '%s  %-9s %-4s %-5s %s\n' "$(date +%H:%M:%S)" "${U:--}" "$A" "$P" "${R:--}" | tee -a "$OUT"
  [ "$U" = "330c" ] && MASKROM=$((MASKROM+1))       # 0x330c = MaskROM
  [ "$A" -gt 0 ] && ANDROID=$((ANDROID+1))
  [ "$P" -gt 0 ] && NET=$((NET+1))
  sleep 3
done

echo | tee -a "$OUT"
echo "========== 汇总 ==========" | tee -a "$OUT"
echo "MaskROM(0x330c) 采样数 : $MASKROM / $N" | tee -a "$OUT"
echo "adb 在线采样数         : $ANDROID / $N" | tee -a "$OUT"
echo "旧 IP 可达采样数       : $NET / $N" | tee -a "$OUT"
echo "ARP 表中板子 MAC       : $(arp_state || echo 无)" | tee -a "$OUT"
echo | tee -a "$OUT"
if [ "$MASKROM" -gt 0 ]; then
  echo "判定 → 【B】boot0 找不到 LOADER，落回 MaskROM，WF7000A 路径不通 → 回滚 16 MiB" | tee -a "$OUT"
  echo "    回滚: tools/ci/flash-boot-region.sh rescue/boot-region-16M-20261110.img" | tee -a "$OUT"
elif [ "$ANDROID" -gt 0 ]; then
  echo "判定 → 【B'】Android 回来了，vendor 链未被替换（LBA8192 未生效）→ 复盘写入" | tee -a "$OUT"
elif [ "$NET" -gt 0 ]; then
  echo "判定 → 【A+】有网络活动，mainline 侧起来了 → 立刻写完整 2.4 GiB Armbian" | tee -a "$OUT"
  echo "    继续: tools/ci/flash-boot-region.sh test/wf7000a-armbian-full.img" | tee -a "$OUT"
else
  echo "判定 → 【A】无 MaskROM、无 Android、静默：首级 loader 已切到 mainline U-Boot，" | tee -a "$OUT"
  echo "    但 16 MiB 里没有 / 分区（从 LBA 32768 起），故停在 U-Boot。→ 写完整镜像" | tee -a "$OUT"
  echo "    继续: tools/ci/flash-boot-region.sh test/wf7000a-armbian-full.img" | tee -a "$OUT"
fi
echo "日志: $OUT" | tee -a "$OUT"

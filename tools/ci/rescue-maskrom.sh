#!/bin/bash
# RK3399 MID 救砖脚本 v2 —— 使用【权威偏移】（parameter mtdparts 实测校验）
#
# 用法：
#   bash tools/ci/rescue-maskrom.sh precise   # 默认：只恢复被破坏的 7 个分区（~1.6GB，快）
#   bash tools/ci/rescue-maskrom.sh full      # 全盘 wl 0（7.8GB，最彻底，20-40 分钟）
#
# 环境变量：
#   WAIT_SEC=900   等待设备出现的秒数（默认 300）
#
# ★ 历史坑：旧版用 rescue/partition-split.txt 的偏移，每一项多 8192 扇区（4MB），
#   导致溢写覆盖 kernel / metadata / verity_mode / baseparamer / frp —— 正是砖机原因。
#   本版全部改用 rescue/PARTITIONS-AUTHORITATIVE.txt 的值（已用特征字节实测验证）。
#
# 前置（必须人工做）：
#   1. 设备彻底断电（带电池：长按电源 15s+）
#   2. 按住 MASKROM/RECOVERY 键（或音量减、或短接 eMMC CLK 到 GND）
#   3. 插 USB-OTG 数据线到 Mac
#   4. 上电，保持按住 2~3 秒后松开

set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
RK="$ROOT/tools/rkdeveloptool/rkdeveloptool"
LOADER="/Volumes/HDD/WorkBuddy/HomeDev/wf7000a/wf7000a-rkloader/out/rk3399_loader_v1.30.130.bin"

MODE="${1:-precise}"
WAIT_SEC="${WAIT_SEC:-300}"
TRIES=$(( WAIT_SEC / 2 ))

ts(){ date +%H:%M:%S; }
say(){ echo "[$(ts)] $*"; }

say "=== RK3399 MID 救砖 v2  mode=$MODE ==="

# ---------- 校验材料 ----------
[ -x "$RK" ] || { echo "FATAL: rkdeveloptool 不存在: $RK"; exit 1; }
[ -f "$LOADER" ] || { echo "FATAL: loader 不存在: $LOADER"; exit 1; }

# precise 模式要恢复的分区：name start_lba file
PRECISE_LIST="
kernel       65536    rescue/kernel.img
resource     32768    rescue/resource.img
system       802816   rescue/system.img
metadata     3948544  rescue/metadata.img
verity_mode  3981312  rescue/verity_mode.img
baseparamer  3981376  rescue/baseparamer.img
frp          3989568  rescue/frp.img
"

if [ "$MODE" = "full" ]; then
  [ -f rescue/rk3399-mid-emmc-full-20261110.img ] || { echo "FATAL: 全盘镜像缺失"; exit 1; }
  say "  全盘镜像 = $(stat -f%z rescue/rk3399-mid-emmc-full-20261110.img) B"
else
  say "  待恢复分区："
  echo "$PRECISE_LIST" | while read -r n l f; do
    [ -z "$n" ] && continue
    [ -f "$f" ] || { echo "    FATAL: 缺失 $f"; exit 1; }
    printf "    %-13s LBA %-9s %12s B  %s\n" "$n" "$l" "$(stat -f%z "$f")" "$f"
  done
fi

# ---------- 等设备出现 ----------
say ""
say "=== 等待 Maskrom/Loader 设备（最多 ${WAIT_SEC}s）==="
say "  现在请：彻底断电 → 按住 MASKROM/音量减 → 插 USB → 上电 → 保持 3s 松开"
FOUND=0
for i in $(seq 1 "$TRIES"); do
  OUT=$("$RK" ld 2>&1)
  if echo "$OUT" | grep -qiE "Maskrom|Loader|Vid=0x2207"; then
    say "  检测到设备："
    echo "$OUT" | sed 's/^/    /'
    FOUND=1
    break
  fi
  [ $((i % 15)) -eq 0 ] && say "  ...仍在等待 ($((i*2))s)"
  sleep 2
done

if [ "$FOUND" -ne 1 ]; then
  echo ""
  echo "=========================================================="
  echo " 未能检测到设备。按顺序尝试："
  echo "  1) 彻底断电（带电池：长按电源 15s+ 放电）"
  echo "  2) 按住【音量减】不放 → 插 USB → 上电 → 3s 后松开（RK 平板最常见）"
  echo "  3) 按住【音量加】+【电源】→ 可能进 recovery（recovery 分区完好）"
  echo "  4) 音量加+音量减+电源 三键齐按 → 部分 RK 板进 Maskrom"
  echo "  5) 拆后盖，短接 eMMC 的 CLK 引脚到 GND 后上电（最可靠）"
  echo "  6) USB 必须是数据线，直连 Mac，不经 Hub"
  echo "=========================================================="
  exit 2
fi

# ---------- Maskrom → 下载 loader ----------
if "$RK" ld 2>&1 | grep -qi "Maskrom"; then
  say ""
  say "=== [1] Maskrom 模式 → 下载 loader 到 RAM ==="
  "$RK" db "$LOADER" 2>&1 | sed 's/^/    /'
  sleep 2
  say "  设备应已转为 Loader："
  "$RK" ld 2>&1 | sed 's/^/    /'
else
  say ""
  say "=== [1] 已是 Loader 模式，跳过 db ==="
fi

# ---------- 写入 ----------
if [ "$MODE" = "full" ]; then
  say ""
  say "=== [2] 全盘写入 wl 0（7.8GB，20-40 分钟，请勿断开）==="
  "$RK" wl 0 "$ROOT/rescue/rk3399-mid-emmc-full-20261110.img" 2>&1 | tail -3
  RC=${PIPESTATUS[0]}
  say "  wl 0 RC=$RC"
  [ "$RC" -ne 0 ] && { echo "FATAL: 全盘写入失败"; exit 3; }
else
  say ""
  say "=== [2] 精确恢复 7 个分区（权威偏移）==="
  FAIL=0
  echo "$PRECISE_LIST" | while read -r n l f; do
    [ -z "$n" ] && continue
    say "  -> $n @ LBA $l ($(stat -f%z "$f") B)"
    "$RK" wl "$l" "$ROOT/$f" 2>&1 | tail -2 | sed 's/^/       /'
    rc=${PIPESTATUS[0]}
    say "     RC=$rc"
    [ "$rc" -ne 0 ] && echo "     FAIL $n" && FAIL=1
  done
fi

# ---------- 复位 ----------
say ""
say "=== [3] 复位设备 ==="
"$RK" rd 2>&1 | sed 's/^/    /'

say ""
say "=== 复位完成，等待设备上线（可用网络 adb 或 USB adb）==="
for i in $(seq 1 80); do
  for target in 10.26.88.129:5555 ""; do
    if [ -n "$target" ]; then
      st=$(adb -s "$target" get-state 2>/dev/null | tr -d '\r\n')
      boot=$(adb -s "$target" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r\n')
    else
      st=$(adb get-state 2>/dev/null | tr -d '\r\n')
      boot=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r\n')
    fi
    if [ "$st" = "device" ] && [ "$boot" = "1" ]; then
      say "  ✅ 设备已启动完成 (target=${target:-usb})"
      exit 0
    fi
  done
  [ $((i % 10)) -eq 0 ] && say "  ...等待启动 ${i}0s"
  sleep 5
done

say "  ⚠️ 未检测到 boot_completed，请肉眼确认屏幕状态"
exit 0

#!/bin/bash
# RK3399 MID —— 原厂固件整刷（不分段）
#
# 用法：
#   WAIT_SEC=900 bash tools/ci/restore-stock.sh
#
# 特点：
#   - 分区偏移全部用 rescue/PARTITIONS-AUTHORITATIVE.txt 实测值（非 partition-split.txt）
#   - system.img 单次整刷 1.5GB，**不分段**（用户要求）
#   - 不刷 userdata（保留原始用户数据 + adb_keys）
#   - 刷完自动 rd 复位
#
# 前置（人工）：
#   彻底断电 → 按住 MASKROM/音量减 → 插 USB-OTG → 上电 → 3s 后松手

set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
RK="$ROOT/tools/rkdeveloptool/rkdeveloptool"
LOADER="/Volumes/HDD/WorkBuddy/HomeDev/wf7000a/wf7000a-rkloader/out/rk3399_loader_v1.30.130.bin"
WAIT_SEC="${WAIT_SEC:-900}"

ts(){ date +%H:%M:%S; }
say(){ echo "[$(ts)] $*"; }

say "=== 原厂整刷（不分段）==="

[ -x "$RK" ]   || { echo "FATAL: rkdeveloptool 缺失"; exit 1; }
[ -f "$LOADER" ] || { echo "FATAL: loader 缺失"; exit 1; }

# name  start_lba  file   —— 按 LBA 递增，跳过 userdata
LIST="
uboot        8192     rescue/uboot.img
trust        16384    rescue/trust.img
misc         24576    rescue/misc.img
resource     32768    rescue/resource.img
kernel       65536    rescue/kernel.img
boot         114688   rescue/boot.img
recovery     180224   rescue/recovery.img
backup       311296   rescue/backup.img
cache        540672   rescue/cache.img
system       802816   rescue/system.img
metadata     3948544  rescue/metadata.img
verity_mode  3981312  rescue/verity_mode.img
baseparamer  3981376  rescue/baseparamer.img
frp          3989568  rescue/frp.img
"

say "待刷分区："
TOTAL=0
echo "$LIST" | while read -r n l f; do
  [ -z "$n" ] && continue
  [ -f "$f" ] || { echo "    FATAL: 缺失 $f"; exit 1; }
  printf "    %-13s LBA %-9s %12s B  %s\n" "$n" "$l" "$(stat -f%z "$f")" "$f"
done
echo ""

# ---------- 等设备 ----------
say "=== 等待 Maskrom/Loader（最多 ${WAIT_SEC}s）==="
say "  操作：彻底断电 → 按住 MASKROM/音量减 → 插 USB-OTG → 上电 → 保持3s松开"
FOUND=0
for i in $(seq 1 $((WAIT_SEC/2))); do
  OUT=$("$RK" ld 2>&1)
  if echo "$OUT" | grep -qiE "Maskrom|Loader|Vid=0x2207"; then
    say "  ✅ 检测到设备："
    echo "$OUT" | sed 's/^/    /'
    FOUND=1; break
  fi
  [ $((i % 20)) -eq 0 ] && say "  ...等待 $((i*2))s"
  sleep 2
done
[ "$FOUND" -eq 1 ] || { echo "FATAL: 未检测到设备"; exit 2; }

# ---------- Maskrom -> Loader ----------
if "$RK" ld 2>&1 | grep -qi "Maskrom"; then
  say "=== [1] 下载 loader 到 RAM ==="
  "$RK" db "$LOADER" 2>&1 | sed 's/^/    /'
  sleep 2
  "$RK" ld 2>&1 | sed 's/^/    /' | head -5
else
  say "=== [1] 已是 Loader，跳过 db ==="
fi

# ---------- 逐分区整刷 ----------
say ""
say "=== [2] 开始写入（system 单次整刷 1.5GB，勿断开）==="
FAILED=""
echo "$LIST" | while read -r n l f; do
  [ -z "$n" ] && continue
  SZ=$(stat -f%z "$f")
  say "  -> $n @ LBA $l  (${SZ} B)"
  "$RK" wl "$l" "$ROOT/$f" 2>&1 | tail -2 | sed 's/^/       /'
  rc=${PIPESTATUS[0]}
  if [ "$rc" -eq 0 ]; then
    say "     RC=0 OK"
  else
    say "     RC=$rc  ✗ FAILED"
  fi
done

# ---------- 复位 ----------
say ""
say "=== [3] 复位设备 ==="
"$RK" rd 2>&1 | sed 's/^/    /'
say "=== 完成。请观察屏幕是否出现原厂开机 logo ==="

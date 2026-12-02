#!/usr/bin/env bash
# 抓到 MaskROM/Loader 立即通知 + 一次写完【完整 7.2GiB 安卓全盘固件】
# 用法: flash-full-android.sh [镜像]
# 默认: rescue/rk3399-mid-emmc-full-20261110.img
#
# 2026-11-11：上一轮误刷了 32MiB 引导区（不是完整固件），本脚本改为整盘。
# 规则：抓到设备立刻发通知；一次 wl 0 写完不分段；只 rd 一次；不自己反复重启。
set -uo pipefail

ROOT="/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup"
RK="$ROOT/tools/rkdeveloptool/rkdeveloptool"
DDR="/Users/wcg/Downloads/RK3399/rk3399_loader_v1.30.130.bin"
IMG="${1:-$ROOT/rescue/rk3399-mid-emmc-full-20261110.img}"
LOG="$ROOT/log/full-android-$(date +%Y%m%d-%H%M%S).log"
mkdir -p "$ROOT/log"

say()    { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$LOG"; }
notify() {
  osascript -e "display notification \"$1\" with title \"RK3399 全盘救砖\" sound name \"Ping\"" >/dev/null 2>&1 || true
  afplay /System/Library/Sounds/Ping.aiff >/dev/null 2>&1 || true
}

[ -x "$RK" ]  || { echo "FATAL: rkdeveloptool 不存在" >&2; exit 9; }
[ -f "$IMG" ] || { echo "FATAL: 全盘镜像不存在: $IMG" >&2; exit 9; }
SZ=$(stat -f%z "$IMG")

# ---------- 0. 立刻通知（抓到即通知，不等刷完）----------
say "========== 已抓到设备，立即通知 =========="
notify "抓到 MaskROM/Loader，开始刷完整安卓全盘固件"
say "镜像 : $IMG"
say "大小 : $SZ B ($((SZ/1048576)) MiB)"
python3 - "$IMG" <<'PY'
import sys,struct
f=open(sys.argv[1],'rb'); h=f.read(512); f.seek(0,2); n=f.tell()
print('  LBA0 头16 = %s  %r'%(h[:16].hex(' '), ''.join(chr(c) if 32<=c<127 else '.' for c in h[:16])))
print('  文件字节数 = %d  扇区数 = %d'%(n,n//512))
PY

# ---------- 1. 设备状态 ----------
OUT=$("$RK" ld 2>&1 || true)
say "设备 : $OUT"
if ! printf '%s' "$OUT" | grep -qiE 'DevNo|0x2207|0x330c'; then
  say "❌ 设备已不在下载模式，未写入任何字节"
  notify "设备已断开，未刷写"
  exit 1
fi

# MaskROM 必须先 db 下载 DDR loader
if printf '%s' "$OUT" | grep -qi '0x330c'; then
  say ">>> MaskROM：先 db 下载 DDR loader"
  [ -f "$DDR" ] || { say "❌ 缺 $DDR"; exit 9; }
  "$RK" db "$DDR" 2>&1 | tail -3 | tee -a "$LOG"
  sleep 3
  notify "DDR loader 已下载，开始整盘写入"
fi

# ---------- 2. 一次写入整盘（不分段）----------
say ">>> 开始【一次性】整盘写入 wl 0 <7.2GiB>（预计 5-10 分钟，勿断线）"
notify "整盘写入进行中，请勿断线"
W=$("$RK" wl 0 "$IMG" 2>&1); WRC=$?
printf '%s\n' "$W" | tail -8 | tee -a "$LOG"
if [ "$WRC" -ne 0 ] || printf '%s' "$W" | grep -qiE 'did not find|failed|error'; then
  say "❌ 整盘写入失败 rc=$WRC；未复位，请别断电"
  notify "整盘写入失败，请查看日志"
  exit 2
fi
say "✅ 整盘写入命令返回成功"
notify "整盘写入完成，正在抽验"

# ---------- 3. 关键扇区抽验（全盘读回 7.2GiB 太慢，抽 6 处）----------
for S in 0 64 8192 16384 32768 114688; do
  ONE=$(mktemp /tmp/rk-full-XXXXXX.bin)
  "$RK" rl "$S" 1 "$ONE" >/dev/null 2>&1
  M=$(dd if="$IMG" bs=512 skip="$S" count=1 2>/dev/null | xxd -p -l 8)
  R=$(xxd -p -l 8 "$ONE" 2>/dev/null)
  if [ "$M" = "$R" ]; then V="✅"; else V="❌不一致"; fi
  say "  LBA $S 镜像=$M 读回=$R $V"
  rm -f "$ONE"
done

# ---------- 4. 只复位一次 ----------
say ">>> 执行一次 rd 复位（之后不再重启）"
notify "整盘刷写完成，执行一次复位"
"$RK" rd 2>&1 | tail -3 | tee -a "$LOG"
say "========== 完成：请松开短接/按键，让设备正常上电 =========="

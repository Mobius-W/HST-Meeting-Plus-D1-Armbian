#!/usr/bin/env bash
# 2026-11-11 13:4x：回退【完整 7.2GiB 安卓全盘固件】验证板子可救回
# 规则：抓到设备立即通知；一次 wl 0 写完不分段；抽验；★ 不执行 rd、不自动重启
#       （微动开关/电池由用户物理控制，避免软件复位与用户上电动作冲突）
set -uo pipefail

ROOT="/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup"
RK="$ROOT/tools/rkdeveloptool/rkdeveloptool"
DDR="/Users/wcg/Downloads/RK3399/rk3399_loader_v1.30.130.bin"
IMG="$ROOT/rescue/rk3399-mid-emmc-full-20261110.img"
LOG="$ROOT/log/android-rescue-$(date +%Y%m%d-%H%M%S).log"
mkdir -p "$ROOT/log"

say()    { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$LOG"; }
notify() {
  osascript -e "display notification \"$1\" with title \"RK3399 安卓救砖\" sound name \"Ping\"" >/dev/null 2>&1 || true
  afplay /System/Library/Sounds/Ping.aiff >/dev/null 2>&1 || true
}

[ -x "$RK" ]  || { echo "FATAL: 无 rkdeveloptool" >&2; exit 9; }
[ -f "$IMG" ] || { echo "FATAL: 无全盘备份 $IMG" >&2; exit 9; }
[ -f "$DDR" ] || { echo "FATAL: 无 DDR loader" >&2; exit 9; }
SZ=$(stat -f%z "$IMG")
[ "$SZ" -eq 7820083200 ] || { echo "FATAL: 备份大小异常 $SZ" >&2; exit 9; }

echo "$LOG" > "$ROOT/log/RESCUE-CURRENT"
say "========== ✅ 抓到设备，立即通知并开刷【完整安卓全盘】 =========="
notify "抓到 MaskROM，立即开始刷完整安卓全盘固件"
say "镜像 : $IMG"
say "大小 : $SZ B / $((SZ/1048576)) MiB / $((SZ/512)) 扇区"
say "SHA  : $(shasum -a 256 "$IMG" | cut -d' ' -f1)"
say "策略 : 一次 wl 0 整盘写入，不分段；不 rd、不自动重启；写完抽验后由用户上电验证"

# 1. 设备状态（只认 rkdeveloptool ld 真列出 DevNo）
OUT="$("$RK" ld 2>&1 | tr '\r' '\n' | head -3)"
say "设备 : $OUT"
if ! printf '%s' "$OUT" | grep -qi 'DevNo'; then
  say "❌ 设备不在下载模式，未写入任何字节"
  notify "设备已掉线，未刷写"
  exit 1
fi

# 2. MaskROM 先 db 下载 DDR loader（仅到 RAM，不写 eMMC）
if printf '%s' "$OUT" | grep -qi '0x330c'; then
  say ">>> MaskROM：db 下载 DDR loader"
  DB="$("$RK" db "$DDR" 2>&1 | tr '\r' '\n')"
  printf '%s\n' "$DB" | tail -3 | tee -a "$LOG"
  if ! printf '%s' "$DB" | grep -qi 'succeeded'; then
    say "❌ db 未成功，停止，未写入任何字节、未复位"
    notify "DDR loader 下载失败，已停止"
    exit 2
  fi
  sleep 3
fi

# 3. 一次写入整盘（不分段）
say ">>> 开始【一次性】整盘写入 wl 0（7.2GiB，预计 5-10 分钟，勿断线）"
notify "整盘写入进行中，请勿断线/断电"
W="$("$RK" wl 0 "$IMG" 2>&1 | tr '\r' '\n')"; WRC=$?
printf '%s\n' "$W" | tail -8 | tee -a "$LOG"
if [ "$WRC" -ne 0 ] || printf '%s' "$W" | grep -qiE 'did not find|failed|error'; then
  say "❌ 整盘写入失败 rc=${WRC}；已停止，未复位，请勿断电"
  notify "整盘写入失败，请查看日志"
  exit 2
fi
say "✅ 整盘写入命令返回成功"
notify "写入完成，正在抽验"

# 4. 关键扇区 + 深分区抽验（14 点，与上午 09:56 同一套）
OK=0; BAD=0
for S in 0 1 64 8192 16384 24576 32768 114688 1081344 2097152 4194304 6291456 8388608 15273599; do
  ONE="$(mktemp /tmp/rk-res-XXXXXX.bin)"
  "$RK" rl "$S" 1 "$ONE" >/dev/null 2>&1
  M="$(dd if="$IMG" bs=512 skip="$S" count=1 2>/dev/null | xxd -p -l 8)"
  R="$(xxd -p -l 8 "$ONE" 2>/dev/null)"
  if [ -n "$M" ] && [ "$M" = "$R" ]; then V="OK"; OK=$((OK+1)); else V="MISMATCH"; BAD=$((BAD+1)); fi
  say "  LBA ${S}  镜像=${M}  读回=${R}  ${V}"
  rm -f "$ONE"
done
say "抽验结果: ${OK} 一致 / ${BAD} 不一致"
say "========== 完成：未执行 rd、未重启。请由用户松开微动开关并正常上电验证 =========="
notify "安卓全盘回退完成（${OK}/14 校验通过），请上电验证"
exit 0

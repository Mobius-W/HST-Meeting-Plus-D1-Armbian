#!/usr/bin/env bash
# 2026-11-11 15:0x：在【Loader 模式】下重刷完整 Android，不切 MaskROM、不 db、不 rd
#
# 背景（1 扇区可逆探针实测，log/WL-COORD-MODE=SHIFTED）：
#   Loader 标注下 `rl` 与 `wl` 共用偏移坐标系：逻辑 LBA x == 物理 user LBA x+8192。
#   直接 `wl 0 <原厂镜像>` 会把整盘写到物理 LBA8192 起并越界，绝对不行。
# 解法：4 MiB 补偿镜像 = 原厂镜像去掉前 8192 扇区，
#   `wl 0 <shifted>` 令 shifted[j] 落到物理 LBA j+8192 == 原厂 LBA j+8192 ⇒ 完全对齐。
#   物理 LBA0..8191（PARM 主份 + 8 份备份 + 已写入的 IDB LBA64..523）原样保留，无需事后恢复 IDB。
# 规则：一次 wl 0 写完不分段；不 rd、不切 MaskROM、不自动重启；写完抽验。

set -uo pipefail
ROOT="/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup"
RK="$ROOT/tools/rkdeveloptool/rkdeveloptool"
IMG="$ROOT/rescue/android-shifted-4M-for-loader-20261111.img"
LOG="$ROOT/log/android-loader-shifted-$(date +%Y%m%d-%H%M%S).log"
mkdir -p "$ROOT/log"

say()    { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$LOG"; }
notify() {
  osascript -e "display notification \"$1\" with title \"RK3399 安卓重刷\" sound name \"Ping\"" >/dev/null 2>&1 || true
  afplay /System/Library/Sounds/Ping.aiff >/dev/null 2>&1 || true
}

[ -x "$RK" ]  || { echo "FATAL: 无 rkdeveloptool" >&2; exit 9; }
[ -f "$IMG" ] || { echo "FATAL: 无补偿镜像" >&2; exit 9; }
SZ=$(stat -f%z "$IMG")
[ "$SZ" -eq 7815888896 ] || { echo "FATAL: 镜像大小异常 $SZ" >&2; exit 9; }

echo "$LOG" > "$ROOT/log/RESCUE-CURRENT"
say "===== 在 Loader 模式重刷完整安卓（4MiB 补偿镜像，不切 MaskROM）====="
notify "抓到设备，开始重刷完整安卓"
say "镜像 : $IMG"
say "大小 : $SZ B / $((SZ/1048576)) MiB / $((SZ/512)) 扇区"
say "SHA  : $(shasum -a 256 "$IMG" | cut -d' ' -f1)"
say "策略 : 一次 wl 0 写完；不 db / 不 rd 3 / 不 rd；前 4MiB(PARM+IDB) 原样保留"

# 1. 设备必须真在线
OUT="$("$RK" ld 2>&1 | tr '\r' '\n' | head -3)"
say "设备 : $OUT"
if ! printf '%s' "$OUT" | grep -qi 'DevNo'; then
  say "设备不在下载模式，未写入任何字节"; notify "设备掉线，未刷写"; exit 1
fi

# 2. 坐标系复核：Loader 偏移视图下逻辑 LBA0 应读到 LOADER 头（物理 8192）
T="$(mktemp /tmp/rk-coordchk-XXXXXX.bin)"
"$RK" rl 0 1 "$T" >/dev/null 2>&1
H="$(xxd -p -l 8 "$T" 2>/dev/null)"
rm -f "$T"
say "坐标系复核: rl LBA0 = $H （期望 4c4f414445522020 = 偏移 8192 视图）"
if [ "$H" != "4c4f414445522020" ]; then
  say "坐标系不符，停止，未写入任何字节"; notify "坐标系异常，已停止"; exit 3
fi

# 3. 一次写入整盘（不分段）
say ">>> 开始【一次性】整盘写入 wl 0（7.2GiB，预计 8-10 分钟，勿断线）"
notify "整盘写入进行中，请勿断线/断电"
W="$("$RK" wl 0 "$IMG" 2>&1 | tr '\r' '\n')"; WRC=$?
printf '%s\n' "$W" | tail -6 | tee -a "$LOG"
if [ "$WRC" -ne 0 ] || printf '%s' "$W" | grep -qiE 'did not find|failed|error'; then
  say "整盘写入失败 rc=${WRC}；已停止，未复位，请勿断电"; notify "写入失败，查看日志"; exit 2
fi
say "整盘写入命令返回成功"
notify "写入完成，正在抽验"

# 4. 抽验：rl 逻辑 S 应等于 shifted[S]（对应物理 S+8192 == 原厂 LBA S+8192）
OK=0; BAD=0
for S in 0 1 64 8192 16384 24576 32768 106496 1081344 2097152 4194304 6291456 8388608 15265407; do
  ONE="$(mktemp /tmp/rk-res2-XXXXXX.bin)"
  "$RK" rl "$S" 1 "$ONE" >/dev/null 2>&1
  M="$(dd if="$IMG" bs=512 skip="$S" count=1 2>/dev/null | xxd -p -l 8)"
  R="$(xxd -p -l 8 "$ONE" 2>/dev/null)"
  if [ -n "$M" ] && [ "$M" = "$R" ]; then V="OK"; OK=$((OK+1)); else V="MISMATCH"; BAD=$((BAD+1)); fi
  say "  LBA ${S}  镜像=${M}  读回=${R}  ${V}"
  rm -f "$ONE"
done
say "抽验结果: ${OK} 一致 / ${BAD} 不一致"
say "===== 完成：未 rd、未切 MaskROM、未重启。前 4MiB 的 PARM 与 IDB 原样保留 ====="
notify "安卓重刷完成（${OK}/14 校验通过），请断电冷启动验证"
exit 0

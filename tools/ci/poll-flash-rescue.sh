#!/usr/bin/env bash
# 轮询抓 Loader/MaskROM -> 立刻一次写入 Android 救砖固件 -> 读回校验 -> 只复位一次
# 用法: poll-flash-rescue.sh [镜像路径]
# 默认: test/android-rescue-32M.img （32 MiB：原厂引导区 + 原厂 resource）
#
# ★ 修复记录（2026-11-11）：旧 flash-boot-region.sh 的 PROJ 少了一层 ".."，
#   RK 被解析成 tools/tools/rkdeveloptool/rkdeveloptool（不存在），
#   导致后台轮询"永远抓不到 Loader"。本脚本全部使用绝对路径。
set -uo pipefail

ROOT="/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup"
RK="$ROOT/tools/rkdeveloptool/rkdeveloptool"
DDR="/Users/wcg/Downloads/RK3399/rk3399_loader_v1.30.130.bin"
IMG="${1:-$ROOT/test/android-rescue-32M.img}"
LOG="$ROOT/log/rescue-$(date +%Y%m%d-%H%M%S).log"
MAX=1800                      # 1 秒 × 1800 = 30 分钟

[ -x "$RK" ]  || { echo "FATAL: rkdeveloptool 不存在: $RK" >&2; exit 9; }
[ -f "$IMG" ] || { echo "FATAL: 镜像不存在: $IMG" >&2; exit 9; }
mkdir -p "$ROOT/log"

say()     { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$LOG"; }
notify()  { osascript -e "display notification \"$1\" with title \"RK3399 救砖\"" >/dev/null 2>&1 || true; }

say "========== 轮询启动（等你把设备弄进 Loader）=========="
say "镜像 : $IMG"
say "大小 : $(stat -f%z "$IMG") B"
say "SHA  : $(shasum -a 256 "$IMG" | cut -d' ' -f1)"
say "工具 : $RK （已验证可执行）"
say "策略 : 1 秒轮询；抓到即刷；一次 wl 写完不分段；写完只 rd 一次"
notify "轮询已启动，请让设备进 Loader"

FOUND=0
for i in $(seq 1 "$MAX"); do
  IO=$(ioreg -p IOUSB -l -w0 2>/dev/null | grep -c '"idVendor" = 5511' || true)
  OUT=$("$RK" ld 2>&1 || true)
  if [ "${IO:-0}" -gt 0 ] || printf '%s' "$OUT" | grep -qiE 'DevNo|0x2207|0x330c'; then
    FOUND=1
    say "✅ 第 ${i}s 抓到设备 —— 状态变化，立即开刷，不再等待"
    printf '%s\n' "$OUT" | tee -a "$LOG"
    notify "抓到 Loader，立即刷入救砖固件"
    break
  fi
  [ $((i % 60)) -eq 0 ] && say "…已等 ${i}s（仍在轮询，未写入任何字节）"
  sleep 1
done
[ "$FOUND" = 1 ] || { say "❌ ${MAX}s 内没等到设备，放弃（未写入任何字节）"; notify "轮询超时，未刷写"; exit 1; }

# MaskROM 模式下必须先 db 下载 DDR loader 才能 wl
if printf '%s' "$OUT" | grep -qi '0x330c'; then
  say ">>> 检测到 MaskROM，先 db 下载 DDR loader"
  [ -f "$DDR" ] || { say "❌ 缺 $DDR；未写入任何字节"; exit 9; }
  "$RK" db "$DDR" 2>&1 | tail -3 | tee -a "$LOG"
  sleep 3
fi

say ">>> 一次写入：wl 0 <整个 32MiB 文件>（不分段，勿断线）"
W=$("$RK" wl 0 "$IMG" 2>&1); WRC=$?
printf '%s\n' "$W" | tail -6 | tee -a "$LOG"
if [ "$WRC" -ne 0 ] || printf '%s' "$W" | grep -qiE 'did not find|failed|error'; then
  say "❌ 写入失败 rc=$WRC；未复位，请别断电，先告诉我"
  notify "写入失败，请查看日志"
  exit 2
fi
say "✅ 写入命令返回成功"

SECS=$(( $(stat -f%z "$IMG") / 512 ))
VF=$(mktemp /tmp/rk-rescue-XXXXXX.bin)
say ">>> 读回 $SECS 扇区做逐字节校验"
if "$RK" rl 0 "$SECS" "$VF" >/dev/null 2>&1 && cmp -s "$IMG" "$VF"; then
  say "✅ 全量逐字节一致（读回 == 写入）"
else
  say "⚠️ 全量读回未完成/不一致，改抽验关键扇区"
  for S in 0 8192 16384 32768; do
    ONE=$(mktemp /tmp/rk-r1-XXXXXX.bin)
    "$RK" rl "$S" 1 "$ONE" >/dev/null 2>&1
    say "  LBA $S 镜像=$(dd if="$IMG" bs=512 skip="$S" count=1 2>/dev/null | xxd -p -l 8) 读回=$(xxd -p -l 8 "$ONE" 2>/dev/null)"
    rm -f "$ONE"
  done
fi
rm -f "$VF"

say ">>> 执行一次 rd 复位（本脚本不会再重启第二次）"
"$RK" rd 2>&1 | tail -3 | tee -a "$LOG"
say "========== 完成：应回 Android，adb 会重新上线 =========="
notify "救砖固件已刷入并复位，等待 Android 启动"

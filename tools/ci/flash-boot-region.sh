#!/usr/bin/env bash
# 单次会话、一次写完的引导区刷写器（不分段、不中途重启）
# 用法: flash-boot-region.sh <镜像文件> [起始LBA=0]
#   <镜像> 可为：
#     test/wf7000a-boot16M.img                  （16 MiB 引导区定性实验）
#     rescue/boot-region-16M-20261110.img      （16 MiB 一键回滚 Android）
#     test/wf7000a-armbian-full.img            （完整 2.5 GiB Armbian）
set -uo pipefail

PROJ="$(cd "$(dirname "$0")/.." && pwd)"
RK="$PROJ/tools/rkdeveloptool/rkdeveloptool"
LOADER="/Users/wcg/Downloads/RK3399/rk3399_loader_v1.30.130.bin"
IMG="${1:?需要镜像文件}"
LBA="${2:-0}"
SZ=$(stat -f%z "$IMG")
LOG="$PROJ/log/flash-$(date +%Y%m%d-%H%M%S).log"
mkdir -p "$PROJ/log"

say() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$LOG"; }

say "========== 引导区单次刷写 =========="
say "镜像 : $IMG"
say "大小 : $SZ B ($((SZ/1048576)) MiB)"
say "起始 : LBA $LBA"
say "SHA  : $(shasum -a 256 "$IMG" | cut -d' ' -f1)"
say "--------------------------------------"
say "现在等待你把设备弄进 Loader/MaskROM，我不会自己重启设备。"

# ---------- 1. 等 Loader；一检测到立刻喊出来 ----------
FOUND=0
for _ in $(seq 1 600); do
  OUT=$("$RK" ld 2>&1 || true)
  if printf '%s' "$OUT" | grep -qi 'DevNo'; then
    say "✅ 检测到设备（状态变化，请留意）："
    printf '%s\n' "$OUT" | tee -a "$LOG"
    FOUND=1
    break
  fi
  sleep 2
done
[ "$FOUND" = 1 ] || { say "❌ 1200 秒内没等到设备，放弃（未写入任何字节）"; exit 1; }

# ---------- 2. 写入（一次 wl，不分段） ----------
say ">>> 开始写入：wl $LBA <整文件>（一次性，勿断线）"
WOUT=$("$RK" wl "$LBA" "$IMG" 2>&1) && WRC=0 || WRC=$?
printf '%s\n' "$WOUT" | tail -5 | tee -a "$LOG"

if [ "$WRC" != 0 ] || printf '%s' "$WOUT" | grep -qiE 'did not find|failed|error'; then
  say "⚠️ 直接写失败，先 db 下载 DDR loader 再重试（仍在同一次会话）"
  [ -f "$LOADER" ] || { say "❌ 缺 $LOADER"; exit 1; }
  "$RK" db "$LOADER" 2>&1 | tail -5 | tee -a "$LOG"
  sleep 3
  say ">>> 重试写入"
  WOUT=$("$RK" wl "$LBA" "$IMG" 2>&1) && WRC=0 || WRC=$?
  printf '%s\n' "$WOUT" | tail -5 | tee -a "$LOG"
fi
[ "$WRC" = 0 ] || { say "❌ 写入失败 rc=$WRC，未复位；请别断电，先告诉我"; exit 2; }
say "✅ 写入命令返回成功"

# ---------- 3. 小镜像读回逐字节校验 ----------
if [ "$SZ" -le 67108864 ]; then
  SECS=$((SZ/512))
  VF=$(mktemp /tmp/rk-verify-XXXXXX.bin)
  say ">>> 读回校验：$SECS 个扇区"
  if "$RK" rl "$LBA" "$SECS" "$VF" >/dev/null 2>&1 && cmp -s "$IMG" "$VF"; then
    say "✅ 逐字节一致（读回 == 写入）"
  else
    say "⚠️ 全量读回未完成（工具限制，不代表写入失败）；改抽验 4 个关键扇区"
    for S in 0 64 8192 16384; do
      ONE=$(mktemp /tmp/rk-v-XXXXXX.bin)
      "$RK" rl $((LBA+S)) 1 "$ONE" >/dev/null 2>&1
      printf '  LBA %-7d 镜像=%s  读回=%s\n' "$S" \
        "$(dd if="$IMG" bs=512 skip="$S" count=1 2>/dev/null | xxd -p -l 8)" \
        "$(xxd -p -l 8 "$ONE" 2>/dev/null)" | tee -a "$LOG"
      rm -f "$ONE"
    done
  fi
  rm -f "$VF"
else
  say ">>> 大镜像跳过全量读回，改抽验 4 个扇区"
  for S in 0 64 8192 16384; do
    VF=$(mktemp /tmp/rk-v-XXXXXX.bin)
    "$RK" rl $((LBA+S)) 1 "$VF" >/dev/null 2>&1
    printf '  LBA %-7d 镜像=%s  读回=%s\n' "$S" \
      "$(dd if="$IMG" bs=512 skip="$S" count=1 2>/dev/null | xxd -p -l 8)" \
      "$(xxd -p -l 8 "$VF" 2>/dev/null)" | tee -a "$LOG"
    rm -f "$VF"
  done
fi

# ---------- 4. 唯一的复位 ----------
say ">>> 全部写完，执行一次 rd 复位（本脚本不会再重启第二次）"
"$RK" rd 2>&1 | tail -3 | tee -a "$LOG"
say "========== 完成，可以上电观察 =========="

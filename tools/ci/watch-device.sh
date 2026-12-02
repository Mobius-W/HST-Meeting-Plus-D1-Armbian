#!/bin/bash
# 纯通知型设备上线轮询：抓到 MaskROM/Loader 立即通知并退出。
# 严格只读：不 db、不 wl、不 rd、不刷写、不重启。
set -uo pipefail
ROOT="/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup"
RK="$ROOT/tools/rkdeveloptool/rkdeveloptool"
LOG="$ROOT/log/watch-$(date +%Y%m%d-%H%M%S).log"
MAX="${1:-1800}"
LOOP="${2:-0}"   # 1 = 边沿触发持续监控（每次离线→上线都通知），0 = 抓到一次即退出
mkdir -p "$ROOT/log"

say()    { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$LOG"; }
notify() {
  osascript -e "display notification \"$1\" with title \"RK3399 设备上线\" sound name \"Ping\"" >/dev/null 2>&1 || true
  afplay /System/Library/Sounds/Ping.aiff >/dev/null 2>&1 || true
}

[ -x "$RK" ] || { say "FATAL: rkdeveloptool 不存在: $RK"; exit 9; }
say "开始纯通知轮询（不刷写、不重启）超时=${MAX}s LOOP=${LOOP} 日志=$LOG"
T=0
SEEN=0
while [ "$T" -lt "$MAX" ]; do
  OUT="$("$RK" ld 2>&1 | head -3)"
  if printf '%s' "$OUT" | grep -qi 'DevNo'; then
    if [ "$SEEN" -eq 0 ]; then
      SEEN=1
      MODE="$(printf '%s' "$OUT" | grep -oiE 'maskrom|loader' | head -1)"
      say "========== ✅ 已抓到设备：${MODE:-未知} =========="
      say "$OUT"
      notify "抓到 ${MODE:-设备}，等待指令；未刷写任何字节"
      [ "$LOOP" -eq 0 ] && { say "轮询结束（只通知，未写入、未复位）"; exit 0; }
    fi
  else
    if [ "$SEEN" -eq 1 ]; then SEEN=0; say "--- 设备离线 ---"; fi
  fi
  sleep 1
  T=$((T+1))
  [ $((T % 60)) -eq 0 ] && say "已监控 ${T}s 当前 SEEN=${SEEN} "
done
say "超时 ${MAX}s，结束监控；全程未写入、未复位"
exit 2

#!/usr/bin/env bash
# Pure READ-ONLY poll for the RK3399 mid board on this iMac.
# On HIT: notify, log the device line, STOP. No db / wl / rd / reset / write.
set -u

ROOT="/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup"
RK="$ROOT/tools/rkdeveloptool/rkdeveloptool"
LOG="$ROOT/log/poll-maskrom-$(date +%Y%m%d-%H%M%S).log"
MAX=1800

mkdir -p "$ROOT/log"
say() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$LOG"; }
notify() {
  osascript -e "display notification \"$1\" with title \"RK3399 MaskROM\" sound name \"Ping\"" >/dev/null 2>&1 || true
  afplay /System/Library/Sounds/Ping.aiff >/dev/null 2>&1 || true
}

[ -x "$RK" ] || { echo "FATAL: rkdeveloptool missing: $RK" >&2; exit 9; }
say "START read-only poll (max ${MAX}s). NO writes, NO db, NO rd."
say "tool=$RK"
notify "轮询已启动，请让设备进 MaskROM"

for i in $(seq 1 "$MAX"); do
  OUT=$("$RK" ld 2>&1 || true)
  IO=$(ioreg -p IOUSB -l -w0 2>/dev/null | grep -ciE 'Rockchip|"idVendor" = 8711|2207' || true)
  if printf '%s' "$OUT" | grep -qiE 'DevNo|0x2207|0x330c' || [ "${IO:-0}" -gt 0 ]; then
    say "=== HIT at ${i}s ==="
    printf '%s\n' "$OUT" | tee -a "$LOG"
    say "ioreg_hits=${IO:-0}"
    if printf '%s' "$OUT" | grep -qi 'maskrom'; then
      MODE="MASKROM"
    elif printf '%s' "$OUT" | grep -qi 'loader'; then
      MODE="LOADER"
    else
      MODE="UNKNOWN (ld empty - USB permission?)"
    fi
    say "MODE=$MODE"
    say "STOP. NOTHING WRITTEN. Waiting for user instruction."
    notify "抓到 $MODE (2207:330C) - 已停住，未写入任何字节"
    exit 0
  fi
  [ $((i % 60)) -eq 0 ] && say "waiting ${i}s (no 2207)"
  sleep 1
done
say "TIMEOUT ${MAX}s, no device seen"
notify "轮询超时，未抓到设备"
exit 1

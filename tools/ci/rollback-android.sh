#!/usr/bin/env bash
# 一键回滚到 vendor Android 引导（boot + resource）
set -euo pipefail
PROJ="$(cd "$(dirname "$0")/.." && pwd)"
RK="$PROJ/tools/rkdeveloptool/rkdeveloptool"
say() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }

say "回滚：resource -> LBA 32768, boot -> LBA 114688"
if adb shell true 2>/dev/null; then adb shell reboot loader || true; fi
for _ in $(seq 1 20); do sleep 2; "$RK" ld 2>&1 | grep -qi loader && break; done
"$RK" wl 32768  "$PROJ/stock/resource.img" 2>&1 | tail -1
"$RK" wl 114688 "$PROJ/stock/boot.img"     2>&1 | tail -1
"$RK" rd 2>&1 | tail -1
say "已复位，应回到 Android 7.1.2"

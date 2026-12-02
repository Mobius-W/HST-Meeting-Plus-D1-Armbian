#!/usr/bin/env bash
# RK3399 MID — 把 mainline Linux 的 boot.img + DTB 刷进 vendor 引导链
#   1) 用 mainline dtb 替换 stock/resource.img 里的 rk-kernel.dtb
#   2) wl 32768   resource-linux.img   (resource 分区)
#   3) wl 114688  boot.img             (boot 分区, 32MB)
# 引导链（boot0 miniloader / LBA 8192 的 vendor U-Boot）一个字节都不动
set -euo pipefail

PROJ="$(cd "$(dirname "$0")/.." && pwd)"
RK="$PROJ/tools/rkdeveloptool/rkdeveloptool"
DIST="${DIST:-/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-linux/dist-linux}"
OUT="${OUT:-$PROJ/slim}"

say() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die() { say "ERROR: $*"; exit 1; }

[ -x "$RK" ] || die "找不到 rkdeveloptool"
[ -f "$DIST/boot.img" ] || die "缺少 $DIST/boot.img"
[ -f "$DIST/rk3399-mid.dtb" ] || die "缺少 $DIST/rk3399-mid.dtb"
mkdir -p "$OUT"

say "1/4 用 mainline dtb 重做 resource.img"
python3 /Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-linux/tools/patch-resource.py \
  "$PROJ/stock/resource.img" "$DIST/rk3399-mid.dtb" -o "$OUT/resource-linux.img"

say "2/4 进入 Loader"
if adb shell true 2>/dev/null; then
  adb shell reboot loader || true
else
  say "adb 不可用，假定设备已在 Loader/MaskROM"
fi
ok=0
for _ in $(seq 1 20); do
  sleep 2
  if "$RK" ld 2>&1 | grep -qi loader; then ok=1; break; fi
done
[ "$ok" = 1 ] || die "没等到 Loader"

say "3/4 写 resource (LBA 32768)"
"$RK" wl 32768 "$OUT/resource-linux.img" 2>&1 | tail -1
say "     写 boot.img (LBA 114688, $(stat -f%z "$DIST/boot.img") B)"
"$RK" wl 114688 "$DIST/boot.img" 2>&1 | tail -1

say "4/4 复位"
"$RK" rd 2>&1 | tail -1
say "已复位。等 beacon / telnet："
say "  监听： nc -u -l -k 9999"
say "  连入： telnet \$(新 IP) 23"

#!/bin/bash
set -u
RK=/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup/tools/rkdeveloptool/rkdeveloptool
IMG=/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup/rescue/rk3399-mid-emmc-full-20261110.img
DEV=10.26.88.129:5555
log(){ echo "[$(date +%H:%M:%S)] $*"; }

log "[1] reboot $DEV -> loader"
adb -s $DEV reboot loader
log "[2] wait loader mode (rkdeveloptool ld)"
for i in $(seq 1 40); do
  if "$RK" ld 2>&1 | grep -qi "found\|rockusb"; then log "loader up @${i}x2s"; break; fi
  sleep 2
done
"$RK" ld
log "[3] wl 0 full stock image ($(stat -f %z "$IMG") bytes)"
"$RK" wl 0 "$IMG"; RC=$?
log "wl RC=$RC"
if [ $RC -ne 0 ]; then log "WL FAILED"; exit 1; fi
log "[4] reset device (rd)"
"$RK" rd
log "[5] wait boot (adb $DEV)"
for i in $(seq 1 90); do
  if adb -s $DEV get-state 2>/dev/null | grep -q device; then log "adb up @${i}x3s"; break; fi
  sleep 3
done
log "state=$(adb -s $DEV get-state 2>&1)"
log "model=$(adb -s $DEV shell getprop ro.product.model 2>&1)"
log "RESCUE_TEST_DONE"

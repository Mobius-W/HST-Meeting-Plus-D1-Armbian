#!/bin/bash
# Verify the slim firmware on the booted device.
set -u
DEV=10.26.88.129:5555
SH="adb -s $DEV shell"
log(){ echo "[$(date +%H:%M:%S)] $*"; }

log "== device =="
$SH getprop ro.product.model 2>&1 | tr -d '\r'
$SH getprop sys.boot_completed 2>&1 | tr -d '\r'
$SH getprop ro.build.display.id 2>&1 | tr -d '\r'

log ""
log "== 1. boot logo (resource.img) =="
$SH 'ls -l /dev/graphics/fb0' 2>&1 | tr -d '\r' | head -2
$SH 'dmesg 2>/dev/null | grep -iE "logo|boot logo" | tail -5' 2>&1 | tr -d '\r'

log ""
log "== 2. bootanimation =="
$SH 'ls -l /system/media/bootanimation.zip' 2>&1 | tr -d '\r'
$SH 'md5sum /system/media/bootanimation.zip' 2>&1 | tr -d '\r'

log ""
log "== 3. su injected =="
$SH 'ls -l /system/xbin/su /system/bin/su' 2>&1 | tr -d '\r'
$SH 'ls -lZ /system/xbin/su' 2>&1 | tr -d '\r' | head -2

log ""
log "== 4. dangbei launcher installed =="
$SH 'pm list packages | grep -i dangbei' 2>&1 | tr -d '\r'
$SH 'pm path com.dangbei.tvlauncher' 2>&1 | tr -d '\r'

log ""
log "== 5. removed apps gone =="
$SH 'pm list packages | grep -iE "fsmeeting|stdone|stresstest|rfTesttool|fota|retaildemo|devicetest"' 2>&1 | tr -d '\r'
log "   (empty above = all removed)"

log ""
log "== 6. default HOME activity =="
$SH 'cmd package resolve-activity -c android.intent.category.HOME -a android.intent.action.MAIN' 2>&1 | tr -d '\r' | head -12
$SH 'dumpsys package preferred-xml 2>/dev/null | grep -A3 -iE "home"' 2>&1 | tr -d '\r' | head -10

log ""
log "== 7. root check via injected su =="
$SH '/system/xbin/su -c id' 2>&1 | tr -d '\r' | head -3
$SH 'id' 2>&1 | tr -d '\r'

log ""
log "== 8. selinux =="
$SH 'getenforce' 2>&1 | tr -d '\r'

log ""
log "== 9. running launcher activity =="
$SH 'dumpsys activity activities 2>/dev/null | grep -iE "mResumedActivity|mFocusedActivity"' 2>&1 | tr -d '\r' | head -4

log ""
log "== 10. free space on /data =="
$SH 'df -h /data' 2>&1 | tr -d '\r' | head -3
log "VERIFY_DONE"

#!/bin/bash
# Flash the slim firmware by LBA offsets (device loader does NOT expose a partition
# table -> rkdeveloptool wlx/ppt both fail with "Not found any partition table!").
#
# ★★★ 偏移来源（2026-11-10 修正）★★★
#   权威值 = 设备 LBA0 Rockchip parameter 的 mtdparts 字段，并用全盘镜像特征字节实测验证：
#     LBA 32768  -> "RSCE" magic        (resource)
#     LBA 802816 -> ext4 53ef + "system" (system)
#   ⚠️ 旧值 40960 / 811008 来自 rescue/partition-split.txt，全部多 8192 扇区(4MB)，
#      导致镜像从分区内 +4MB 处开始写、尾部 4MB 溢写覆盖 kernel / metadata ——
#      这是 2026-11-10 设备变砖的真正原因（与 dm-verity 无关）。
set -u
ROOT=/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup
RK=$ROOT/tools/rkdeveloptool/rkdeveloptool
SYS=$ROOT/slim/system.img
RES=$ROOT/slim/resource.img
DEV=10.26.88.129:5555

# ---- 权威 LBA ----
SYS_LBA=802816      # system   : 3145728 sectors = 1610612736 B
RES_LBA=32768       # resource :   32768 sectors =   16777216 B
KRN_LBA=65536       # kernel   :   49152 sectors =   25165824 B (若需一并修复)
META_LBA=3948544    # metadata :   32768 sectors =   16777216 B

log(){ echo "[$(date +%H:%M:%S)] $*"; }

log "[0] 安全自检：镜像尺寸必须 <= 分区尺寸"
SYS_SZ=$(stat -f%z "$SYS"); RES_SZ=$(stat -f%z "$RES")
log "      system.img   = $SYS_SZ B  (分区 $(( 3145728*512 )) B)  $( [ "$SYS_SZ" -le $((3145728*512)) ] && echo OK || echo OVERFLOW)"
log "      resource.img = $RES_SZ B  (分区 $(( 32768*512 )) B)   $( [ "$RES_SZ" -le $((32768*512)) ] && echo OK || echo OVERFLOW)"
[ "$SYS_SZ" -le $((3145728*512)) ] || { log "!! system.img 超出分区，拒绝写入"; exit 1; }
[ "$RES_SZ" -le $((32768*512)) ]   || { log "!! resource.img 超出分区，拒绝写入"; exit 1; }

log "[1] 目标偏移（权威值）"
log "      system   LBA=$SYS_LBA   ($(( SYS_LBA*512 )) B 起)"
log "      resource LBA=$RES_LBA   ($(( RES_LBA*512 )) B 起)"

log "[2] ensure loader mode"
if "$RK" ld 2>&1 | grep -qiE "loader|maskrom"; then
  log "      already in loader/maskrom mode"
else
  log "      rebooting $DEV -> loader"
  adb -s $DEV reboot loader
  for i in $(seq 1 60); do
    if "$RK" ld 2>&1 | grep -qiE "loader|maskrom"; then log "      loader up @${i}x2s"; break; fi
    sleep 2
  done
fi
"$RK" ld

# Maskrom 需先下 loader
if "$RK" ld 2>&1 | grep -qi "maskrom"; then
  log "      in Maskrom -> downloading loader"
  "$RK" db /Volumes/HDD/WorkBuddy/HomeDev/wf7000a/wf7000a-rkloader/out/rk3399_loader_v1.30.130.bin
  sleep 2
fi

log "[3] wl $SYS_LBA system.img  (1.5 GB)"
"$RK" wl "$SYS_LBA" "$SYS"; RC=$?
log "      wl system RC=$RC"
if [ $RC -ne 0 ]; then log "!! SYSTEM WRITE FAILED"; exit 1; fi

log "[4] wl $RES_LBA resource.img (16 MB)"
"$RK" wl "$RES_LBA" "$RES"; RC=$?
log "      wl resource RC=$RC"
if [ $RC -ne 0 ]; then log "!! RESOURCE WRITE FAILED"; exit 1; fi

log "[5] reset device (rd)"
"$RK" rd

log "[6] wait for android boot"
BOOT=0
for i in $(seq 1 140); do
  ST=$(adb -s $DEV get-state 2>/dev/null | tr -d '\r')
  if [ "$ST" = "device" ]; then
    BS=$(adb -s $DEV shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
    if [ "$BS" = "1" ]; then log "      boot_completed=1 @${i}x3s"; BOOT=1; break; fi
  fi
  sleep 3
done
log "      adb state=$(adb -s $DEV get-state 2>&1 | tr -d '\r')"
log "      model=$(adb -s $DEV shell getprop ro.product.model 2>&1 | tr -d '\r')"
if [ $BOOT -ne 1 ]; then log "!! boot_completed never became 1"; fi
log "SLIM_FLASH_DONE"

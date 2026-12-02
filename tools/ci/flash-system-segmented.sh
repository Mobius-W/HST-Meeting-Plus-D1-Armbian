#!/bin/bash
# 分段重试刷 system 分区（解决 rkdeveloptool 写 1.5GB 单文件中途断流问题）
#
# 背景：2026-11-10 18:33 用 wl 802816 写 1.5GB system.img，写到 77% 报
#       "Write LBA failed!"，USB 传输中断、设备掉出 Loader。
#       改为 4 × 384MB 分段写入，每段独立重试，掉线自动重连。
#
# 用法：
#   bash tools/ci/flash-system-segmented.sh
#   WAIT_SEC=1200 bash tools/ci/flash-system-segmented.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
RK="$ROOT/tools/rkdeveloptool/rkdeveloptool"
LOADER="/Volumes/HDD/WorkBuddy/HomeDev/wf7000a/wf7000a-rkloader/out/rk3399_loader_v1.30.130.bin"

SYS_BASE=802816     # system 分区起始 LBA（权威值）
SEG=786432          # 每段 786432 sectors = 384 MiB
NSEG=4
MAX_RETRY=4
WAIT_SEC="${WAIT_SEC:-900}"

ts(){ date +%H:%M:%S; }
say(){ echo "[$(ts)] $*"; }

# ---------- 等设备（Loader 或 Maskrom）----------
wait_dev(){
  local limit=$1 i dev
  for i in $(seq 1 $((limit/2))); do
    dev=$("$RK" ld 2>&1)
    if echo "$dev" | grep -qiE "Maskrom|Loader"; then
      echo "$dev"
      return 0
    fi
    [ $((i % 10)) -eq 0 ] && say "  ...探测中 $((i*2))s"
    sleep 2
  done
  return 1
}

ensure_loader(){
  local dev retry=0
  while [ $retry -lt 3 ]; do
    dev=$("$RK" ld 2>&1)
    if echo "$dev" | grep -qi "Loader"; then return 0; fi
    if echo "$dev" | grep -qi "Maskrom"; then
      say "  Maskrom → 下载 loader"
      "$RK" db "$LOADER" 2>&1 | tail -2 | sed 's/^/    /'
      sleep 2
      continue
    fi
    say "  设备不在 Loader，等待重新出现（最多 ${WAIT_SEC}s）..."
    dev=$(wait_dev "$WAIT_SEC") || { say "  ✗ 等待超时"; return 1; }
    echo "$dev" | sed 's/^/    /'
    retry=$((retry+1))
  done
  return 1
}

say "=== 分段刷 system 分区 (base LBA=$SYS_BASE, ${NSEG}×${SEG} sectors) ==="
for i in 1 2 3 4; do
  f="$ROOT/slim/sys-p$i.img"
  [ -f "$f" ] || { say "FATAL: 缺 $f"; exit 1; }
done

say "等待设备进入 Loader/Maskrom（最多 ${WAIT_SEC}s）..."
say "  请给设备上电（或长按电源键），它会尝试启动 Android 并失败"
dev=$(wait_dev "$WAIT_SEC") || {
  echo ""
  echo "==========================================================="
  echo " 未检测到设备。请："
  echo "  1) 断开电源，等 10 秒，再上电"
  echo "  2) 若屏幕显示 logo 后卡住，说明 U-Boot 已在跑，可再多等一会"
  echo "  3) 反复上电 / 长按电源键 15 秒 试触发 Loader"
  echo "==========================================================="
  exit 2
}
echo "$dev" | sed 's/^/    /'

# ---------- 逐段写入 ----------
FAILED=""
for i in 1 2 3 4; do
  LBA=$(( SYS_BASE + (i-1)*SEG ))
  f="$ROOT/slim/sys-p$i.img"
  sz=$(stat -f%z "$f")
  say ""
  say "=== 段 $i/$NSEG  LBA $LBA  ($sz B) ==="
  ok=0
  attempt=0
  while [ $attempt -lt $MAX_RETRY ]; do
    attempt=$((attempt+1))
    ensure_loader || { say "  设备不可用，跳过重试"; break; }
    say "  尝试 $attempt/$MAX_RETRY ..."
    "$RK" wl "$LBA" "$f" 2>&1 | tail -2 | sed 's/^/     /'
    rc=${PIPESTATUS[0]}
    if [ "$rc" -eq 0 ]; then
      say "  ✓ 段 $i 写入成功"
      ok=1
      break
    fi
    say "  ✗ 段 $i 失败 (rc=$rc)，重试中..."
    sleep 2
  done
  [ "$ok" -ne 1 ] && { FAILED="$FAILED $i"; say "  !! 段 $i 最终失败"; }
done

if [ -n "$FAILED" ]; then
  say ""
  say "!! 失败的段:$FAILED —— 重新运行本脚本可只补写（脚本会全写，但失败段会重试）"
  exit 3
fi

say ""
say "=== 全部 4 段写入成功 ==="
say "=== 刷 metadata 等尾部小分区，确保 system 尾部环境一致 ==="
for pair in "3948544 rescue/metadata.img" "3981312 rescue/verity_mode.img" "3981376 rescue/baseparamer.img" "3989568 rescue/frp.img"; do
  set -- $pair
  LBA=$1; F="$ROOT/$2"
  [ -f "$F" ] || { say "  跳过（缺 $F）"; continue; }
  ensure_loader || break
  say "  -> LBA $LBA  $(basename "$F")"
  "$RK" wl "$LBA" "$F" 2>&1 | tail -1 | sed 's/^/     /'
  say "     RC=${PIPESTATUS[0]}"
done

say ""
say "=== 复位设备 ==="
"$RK" rd 2>&1 | sed 's/^/    /'
say "=== 等待 Android 启动 ==="
for i in $(seq 1 100); do
  st=$(adb -s 10.26.88.129:5555 get-state 2>/dev/null | tr -d '\r\n')
  boot=$(adb -s 10.26.88.129:5555 shell getprop sys.boot_completed 2>/dev/null | tr -d '\r\n')
  if [ "$st" = "device" ] && [ "$boot" = "1" ]; then
    say "  ✅ 启动完成 boot_completed=1"
    exit 0
  fi
  [ $((i % 10)) -eq 0 ] && say "  ...等待 ${i}0s (state=$st)"
  sleep 5
done
say "  ⚠️ 未检测到 boot_completed，请看屏幕"
exit 0

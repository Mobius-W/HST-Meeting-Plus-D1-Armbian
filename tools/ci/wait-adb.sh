#!/bin/bash
# 等待设备以 adb 形式上线（USB 或 网络），并报告关键状态
# 用法: WAIT_SEC=1200 bash tools/ci/wait-adb.sh
set -u
cd "$(dirname "$0")/../.." || exit 1
WAIT_SEC="${WAIT_SEC:-900}"
NET=10.26.88.129:5555

ts(){ date +%H:%M:%S; }
say(){ echo "[$(ts)] $*"; }

say "=== 等待 adb 上线（USB 或 ${NET}），最多 ${WAIT_SEC}s ==="
FOUND=0
for i in $(seq 1 $((WAIT_SEC/3))); do
  # 网络 adb：先 ping 再 connect
  if ping -c 1 -W 800 10.26.88.129 >/dev/null 2>&1; then
    adb connect "${NET}" >/dev/null 2>&1
  fi

  LIST=$(adb devices 2>/dev/null | sed -n '2,$p' | grep -v '^$')
  if [ -n "$LIST" ]; then
    # 过滤掉 offline / 未授权之外的可用条目
    if echo "$LIST" | grep -qE "device$|unauthorized|offline"; then
      say "检测到 adb 条目："
      echo "$LIST" | sed 's/^/    /'
      if echo "$LIST" | grep -qE "device$"; then
        say "✅ 有可用(已授权)设备"
        FOUND=1
      else
        say "⚠️ 设备存在但未授权/offline —— 请在设备屏幕点「允许 USB 调试」"
      fi
      if [ "$FOUND" -eq 1 ]; then break; fi
    fi
  fi

  # 顺带探测 loader
  RK="$PWD/tools/rkdeveloptool/rkdeveloptool"
  if [ -x "$RK" ]; then
    if "$RK" ld 2>&1 | grep -q "DevNo="; then
      say "检测到 rockusb 设备："
      "$RK" ld 2>&1 | sed 's/^/    /'
      break
    fi
  fi

  [ $((i % 10)) -eq 0 ] && say "  ...等待 $((i*3))s (adb条目数=$(echo "$LIST" | grep -c . ))"

  sleep 3
done

echo ""
say "=== 最终状态 ==="
adb devices 2>&1 | sed 's/^/  /'
for p in ro.product.model ro.build.version.release sys.boot_completed ro.boot.veritymode; do
  v=$(adb -s "${NET}" shell getprop "$p" 2>/dev/null | tr -d '\r\n')
  [ -z "$v" ] && v=$(adb shell getprop "$p" 2>/dev/null | tr -d '\r\n')
  echo "  $p = ${v:-<无>}"
done
echo ""
say "=== system 挂载与 verity 线索 ==="
adb -s "${NET}" shell "mount | grep -E ' /system | /dev/block/dm-' " 2>/dev/null | sed 's/^/  /'
adb -s "${NET}" shell "getprop | grep -i verity" 2>/dev/null | sed 's/^/  /'
say "WAIT_ADB_DONE"

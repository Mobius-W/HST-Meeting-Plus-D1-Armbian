#!/bin/bash
# 用本地 debugfs 只读清点 system.img 的应用与关键文件，产出基线清单
# 用法: enumerate-system.sh <system.img> <out_dir>
set -e
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DBG="$SCRIPT_DIR/../debugfs-macos/debugfs"
SYS="$1"; OUT="$2"
[ -x "$DBG" ] || { echo "debugfs 不可用: $DBG"; exit 1; }
mkdir -p "$OUT"

echo "=== build.prop ==="
"$DBG" -R "cat /system/build.prop" "$SYS" > "$OUT/build.prop" 2>/dev/null || echo "(read failed)"
grep -E "ro.build.version|ro.product.model|ro.product.manufacturer|ro.product.brand|ro.product.name|ro.build.display.id|ro.build.fingerprint" "$OUT/build.prop" 2>/dev/null || true

# 列出 /system/app 与 /system/priv-app 顶层（每个目录 = 一个 app）
for d in app priv-app; do
  echo "=== /system/$d ===" 
  "$DBG" -R "ls -l /system/$d" "$SYS" 2>/dev/null | awk 'NF>=1 && $1 ~ /^[0-9]+$/ {print $NF}' | sort > "$OUT/${d}.list" || true
  echo "  共 $(wc -l < "$OUT/${d}.list") 项 -> $OUT/${d}.list"
done

# 也列出 vendor/app, system_ext/app（若有）
for d in vendor/app vendor/priv-app system_ext/app system_ext/priv-app; do
  if "$DBG" -R "ls /system/$d" "$SYS" >/dev/null 2>&1; then
    echo "=== /system/$d ==="
    "$DBG" -R "ls -l /system/$d" "$SYS" 2>/dev/null | awk 'NF>=1 && $1 ~ /^[0-9]+$/ {print $NF}' | sort > "$OUT/$(echo $d|tr / _).list" || true
    echo "  共 $(wc -l < "$OUT/$(echo $d|tr / _).list") 项"
  fi
done

echo "=== /system/xbin /system/bin 已有的 su/root 相关 ==="
"$DBG" -R "ls -l /system/xbin" "$SYS" 2>/dev/null | awk '{print $NF}' | grep -iE "su|daemonsu|magisk|root" || echo "  (无)"
"$DBG" -R "ls -l /system/bin" "$SYS" 2>/dev/null | awk '{print $NF}' | grep -iE "su|daemonsu|magisk|root" || echo "  (无)"

echo "DONE -> $OUT"

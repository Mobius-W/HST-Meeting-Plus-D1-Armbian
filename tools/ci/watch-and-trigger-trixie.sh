#!/usr/bin/env bash
# 夜间条件监视器（纯 CI 侧，不碰设备、不刷机、不复位）
#
# 用户指令：「如果写入还是不成功，就再编译一份 trixie 的固件」。
# 本监视器只在路径1 无人值守脚本【明确失败】时，自动触发一次 trixie 编译：
#   - stage 文件以 FAIL / ABORT 开头  -> 触发（trigger 脚本自带并发门禁）
#   - REPORT.txt 已生成              -> 路径1 跑完（含引导观察待裁决），按纪律不触发，退出
#   - 到达 07:45 硬截止 / 已触发过    -> 退出
# ★ 不自动下载 artifact、不自动实刷、不切路径2、不动正在运行的 unattended 脚本。
# ★ REPORT 里「仍为 Loader/Maskrom」按既有纪律不能判定引导失败，故此处一律不触发。

set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
WORK="$ROOT/rescue/pre-flash-20261115-231504"
STAGE="$WORK/stage"
REPORT="$WORK/REPORT.txt"
TRIGGER="$ROOT/tools/ci/trigger-trixie-build.sh"
DONE="$ROOT/log/trixie-run-id.txt"
LOG="$ROOT/log/trixie-watch.log"
LOCK="/tmp/rk3399-mid-trixie-watch.lock"
DEADLINE="$(date -j -f '%Y-%m-%d %H:%M:%S' '2026-11-16 07:45:00' +%s)"

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*" >> "$LOG"; }

# ---------- 防重入 ----------
if [ -e "$LOCK" ]; then
  OLD="$(cat "$LOCK" 2>/dev/null)"
  if kill -0 "$OLD" 2>/dev/null; then log "已有实例 pid=$OLD，退出"; exit 0; fi
fi
echo $$ > "$LOCK"
trap 'rm -f "$LOCK"' EXIT

log "======== 监视器启动：条件=stage 以 FAIL/ABORT 开头；硬截止 07:45；最多触发一次 ========"

while [ "$(date +%s)" -lt "$DEADLINE" ]; do
  if [ -f "$DONE" ]; then log "trixie 已触发过（$DONE），退出"; break; fi

  if [ -f "$REPORT" ]; then
    log "REPORT.txt 已生成 -> 路径1 跑完（引导观察待裁决），按纪律不自动触发，退出"
    break
  fi

  if [ -f "$STAGE" ] && grep -qE '^(FAIL|ABORT)' "$STAGE"; then
    log "检出明确失败：$(cat "$STAGE")；等 20s 让无人值守脚本退出"
    sleep 20
    for i in $(seq 1 12); do
      if [ "$(date +%s)" -ge "$DEADLINE" ]; then log "到达 07:45 硬截止，停止"; break 2; fi
      log "尝试触发 trixie 编译（第 $i 次；触发脚本自带并发门禁）"
      if bash "$TRIGGER" >> "$LOG" 2>&1; then
        log "✅ trixie dispatch 成功，run id 见 $DONE"
        break 2
      fi
      log "门禁未通过或 API 失败，120s 后重试"
      sleep 120
    done
    break
  fi

  sleep 60
done

log "======== 监视器结束 ========"

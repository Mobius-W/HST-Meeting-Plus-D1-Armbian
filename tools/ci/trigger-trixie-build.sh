#!/usr/bin/env bash
# 路径1（noble）写入/引导验证「不成功」后，再编译一份 trixie 固件。
#
# ★ 只编译：不下载 artifact、不刷机、不复位、不改设备状态。
# ★ 硬门禁：build-armbian.yml 下必须没有任何 queued/in_progress 的 run，且
#   基准 run 43725912329 必须 completed。原因：workflow 的
#     concurrency.group = armbian-${{ github.ref }} / cancel-in-progress: true
#   同 ref 触发新 run 会直接【取消】正在编译的 noble run，而夜间无人值守脚本
#   正按固定 RUN_ID=43725912329 等它的 artifact —— 抢跑会让路径1 永久卡死。
# ★ 凭据运行时从钥匙串取，不写入任何文件、不打印。
#
# 用法（在 rk3399-mid-backup 目录下）：
#   DRY_RUN=1 bash tools/ci/trigger-trixie-build.sh   # 只查门禁，不触发
#   bash tools/ci/trigger-trixie-build.sh             # 真触发，输出新 run id
#
# 判据文档：rk3399-mid-linux/docs/trixie-备选编译-20261115.md

set -euo pipefail

OWNER="Mobius-W"
REPO="rk3399-mid-linux"
WF="build-armbian.yml"
BASE_RUN="43725912329"
API="https://api.github.com/repos/${OWNER}/${REPO}"

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
LOGDIR="$ROOT/log"
LOGFILE="$LOGDIR/trixie-build-trigger.log"
RUNFILE="$LOGDIR/trixie-run-id.txt"
mkdir -p "$LOGDIR"

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*" | tee -a "$LOGFILE"; }

TOK="$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill | sed -n 's/^password=//p')"
[ -n "$TOK" ] || { log "FAIL 取不到 GitHub 凭据"; exit 1; }

api() {
  curl -sS --fail --max-time 60 \
    -H "Authorization: Bearer ${TOK}" \
    -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    "$@"
}

# ---------- 门禁 1：基准 run 必须已结束 ----------
BASE_STATE="$(api "${API}/actions/runs/${BASE_RUN}" \
  | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d.get("status",""))')"
log "基准 run ${BASE_RUN} status=${BASE_STATE}"
[ "$BASE_STATE" = "completed" ] || {
  log "FAIL 基准 run 仍为 ${BASE_STATE}；禁止触发（concurrency 会取消它）"
  exit 2
}

# ---------- 门禁 2：本 workflow 没有运行中/排队的 run ----------
RUNS_JSON="$(api "${API}/actions/workflows/${WF}/runs?per_page=30")"
BUSY="$(printf '%s' "$RUNS_JSON" | python3 -c '
import sys,json
d=json.load(sys.stdin)
rs=[r for r in d.get("workflow_runs",[]) if r.get("status")!="completed"]
print(" ".join("%s:%s"%(r["id"],r["status"]) for r in rs))
')"
[ -z "$BUSY" ] || { log "FAIL 仍有运行中的 run: ${BUSY}（会互相取消）"; exit 2; }

# 触发前最新的 workflow_dispatch run id（用于事后定位新 run）
BEFORE_ID="$(api "${API}/actions/workflows/${WF}/runs?event=workflow_dispatch&per_page=1" \
  | python3 -c '
import sys,json
d=json.load(sys.stdin)
rs=d.get("workflow_runs",[])
print(max((r["id"] for r in rs), default=0))
')"

log "门禁 PASS：基准 run completed，本 workflow 无运行中 run；dispatch 基线 id=${BEFORE_ID}"
if [ "${DRY_RUN:-0}" = "1" ]; then
  log "DRY_RUN=1 -> 不触发。条件满足时去掉 DRY_RUN 重跑即可。"
  exit 0
fi

# ---------- 触发 trixie 编译 ----------
api -X POST \
  -d '{"ref":"main","inputs":{"release":"trixie","desktop":"false"}}' \
  "${API}/actions/workflows/${WF}/dispatches" >/dev/null
log "workflow_dispatch 已发送：ref=main release=trixie desktop=false（BUILD_MINIMAL=yes / BRANCH=current）"

# ---------- 定位新 run id（dispatch 不返回 run id） ----------
NEW_ID=""
for _i in $(seq 1 20); do
  J="$(api "${API}/actions/workflows/${WF}/runs?event=workflow_dispatch&per_page=5")"
  NEW_ID="$(printf '%s' "$J" | python3 -c '
import sys,json
base=int(sys.argv[1])
d=json.load(sys.stdin)
rs=[r for r in d.get("workflow_runs",[]) if r["id"]>base]
print(max((r["id"] for r in rs), default=""))
' "$BEFORE_ID")"
  [ -n "$NEW_ID" ] && break
  sleep 3
done

[ -n "$NEW_ID" ] || { log "WARN dispatch 已发送，但 60s 内未枚举到新 run；请手动查 runs 列表"; exit 3; }
printf '%s\n' "$NEW_ID" > "$RUNFILE"
log "trixie run id = ${NEW_ID} （已写入 ${RUNFILE}）"
log "下一步（人工/后续轮次判定后再做）："
log "  1) 轮询 https://api.github.com/repos/${OWNER}/${REPO}/actions/runs/${NEW_ID} 至 completed"
log "  2) 下载 artifact 并跑与路径1 相同的引导锚点硬校验"
log "  3) 若需实刷：【复制】unattended-mainline-flash.sh 为新文件再改 RUN_ID，不要改正在运行的原脚本"
log "  4) 不自动复位、不自动切路径2、不自动刷机"

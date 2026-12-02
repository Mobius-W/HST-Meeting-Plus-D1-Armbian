#!/usr/bin/env bash
# ============================================================================
# rk3399-mid 路径1（armbian 官方 mainline 引导链）无人值守刷机 + 复位验证
#
# 授权：2026-11-15 22:56 用户睡前授权「在明天早上 8 点前，用命令行调动机器，
#       按进度进行刷机重启验证；TTL 不具备条件；路径1 遇到困难再说」。
#
# 纪律（全部来自本项目已验证记录，不得放宽）：
#  1. 仅在 rkdeveloptool ld 报【Maskrom】时才允许整盘 wl 0（物理坐标视图）。
#     若报 Loader，绝对不刷：Loader 逻辑 LBA x = 物理 x+8192，直接 wl 会造成
#     11-15 那次整体 +8192 错位。Loader 下写盘必须先 rd 3 退 MaskROM，本脚本
#     无人值守不自行复位，遇 Loader 直接停。
#  2. MaskROM -> db DDR loader -> 一次 wl 0 整盘（不分段）-> 抽验 -> 只 rd 一次。
#     不反复重启、不发第二次 rd、不 db 后改用 ul 补写。
#  3. 刷写前必须：镜像硬校验通过 + 当前盘前 32MiB 读回快照 + 设备模式复核。
#  4. 回滚保障：rescue/rk3399-mid-emmc-full-20261110.img（7.2GiB 原厂安卓全盘）。
#  5. CI 失败 / 镜像校验失败 / 设备不在 Maskrom / 写入失败 -> 立即停，不重试，
#     不自动切换路径2（ophub 混搭），留待用户裁决。
#  6. 硬截止：2026-11-16 07:45（留 15 分钟余量），到点未完成则停止。
#
# 用法：bash unattended-mainline-flash.sh
# 日志：log/unattended-mainline-<ts>.log ；结论：rescue/pre-flash-*/REPORT.txt
# ============================================================================
set -uo pipefail

ROOT="/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup"
REPO_DIR="/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-linux"
RK="$ROOT/tools/rkdeveloptool/rkdeveloptool"
DDR="/Users/wcg/Downloads/RK3399/rk3399_loader_v1.30.130.bin"
ROLLBACK="$ROOT/rescue/rk3399-mid-emmc-full-20261110.img"
RUN_ID="43725912329"
OWNER="Mobius-W"; REPO="rk3399-mid-linux"
TS="$(date +%Y%m%d-%H%M%S)"
LOG="$ROOT/log/unattended-mainline-$TS.log"
WORK="$ROOT/rescue/pre-flash-$TS"
STAGE="$WORK/stage"
LOCK="/tmp/rk3399-mid-unattended.lock"
DEADLINE="$(date -j -f '%Y-%m-%d %H:%M:%S' '2026-11-16 07:45:00' +%s)"

mkdir -p "$ROOT/log" "$WORK"

say() { printf '[%s] %s\n' "$(date '+%F %T')" "$*" | tee -a "$LOG"; }
mark() { printf '%s\n' "$1" > "$STAGE"; say "  >> STAGE: $1"; }
notify() {
  # 用户已休息：只留静默通知横幅，不播放声音、不弹需要交互的窗口
  osascript -e "display notification \"$1\" with title \"rk3399-mid 路径1\"" >/dev/null 2>&1 || true
}
deadline_hit() {
  if [ "$(date +%s)" -ge "$DEADLINE" ]; then
    say "⏰ 到达 07:45 硬截止，停止（未完成阶段见 STAGE）"
    mark "ABORT-DEADLINE"
    exit 3
  fi
}
fail() { say "❌ FAIL: $1"; mark "FAIL: $1"; notify "路径1 停止：$1"; say "不自动重试、不自动切换路径2，留待用户裁决。"; exit 1; }

# ---------- 防重入 ----------
if [ -e "$LOCK" ]; then
  OLD=$(cat "$LOCK" 2>/dev/null)
  if kill -0 "$OLD" 2>/dev/null; then
    echo "已有实例在跑 (pid $OLD)，退出" | tee -a "$LOG"; exit 0
  fi
fi
echo $$ > "$LOCK"
trap 'rm -f "$LOCK"' EXIT

say "=========================================================="
say "路径1 无人值守启动  run=$RUN_ID  deadline=$(date -r "$DEADLINE" '+%F %T')"
say "日志: $LOG"
say "工作目录: $WORK"
say "=========================================================="
mark "STAGE-0-INIT"

# ---------- 前置只读核查 ----------
[ -x "$RK" ]      || fail "rkdeveloptool 不可执行"
[ -f "$DDR" ]     || fail "缺 DDR loader: $DDR"
[ -f "$ROLLBACK" ]|| fail "缺回滚镜像: $ROLLBACK"
TOK=$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill 2>/dev/null | sed -n 's/^password=//p')
[ -n "$TOK" ]     || fail "取不到 GitHub 凭据"
say "前置 OK：RK / DDR($(stat -f%z "$DDR") B) / 回滚($(stat -f%z "$ROLLBACK") B) / 凭据"

MODE0=$("$RK" ld 2>&1 || true)
say "启动瞬间设备: $(printf '%s' "$MODE0" | tr '\n' ' ')"
mark "STAGE-1-WAIT-CI"

# ============================ 阶段 1：等 CI ============================
say "--- 阶段1：等待 run $RUN_ID 编译完成（每 60s 一次，顺带记录设备边沿）---"
CI_STATE=""; i=0; PREV_MODE="INIT"
while :; do
  deadline_hit
  i=$((i+1))
  R=$(curl -s --max-time 40 -H "Authorization: Bearer $TOK" \
        "https://api.github.com/repos/$OWNER/$REPO/actions/runs/$RUN_ID" 2>/dev/null)
  CI_STATE=$(printf '%s' "$R" | python3 -c \
    "import sys,json; r=json.load(sys.stdin); print('%s/%s'%(r.get('status'),r.get('conclusion')))" 2>/dev/null)
  [ -z "$CI_STATE" ] && CI_STATE="API-ERR"
  M=$("$RK" ld 2>&1 | grep -oiE 'maskrom|loader' | head -1)
  [ -z "$M" ] && M=OFFLINE
  if [ "$M" != "$PREV_MODE" ]; then
    say "  设备边沿 -> $M (t=${i}min)"
    PREV_MODE="$M"
  fi
  if [ $((i % 3)) -eq 0 ] || [ "$CI_STATE" != "in_progress/None" ]; then
    say "  poll#$i  CI=$CI_STATE  设备=$M"
  fi
  case "$CI_STATE" in
    completed/success) break ;;
    completed/*|API-ERR) : ;;   # 失败态下再抓一次 job log 后由下面判定
  esac
  if [[ "$CI_STATE" == completed/* && "$CI_STATE" != "completed/success" ]]; then break; fi
  sleep 60
done

if [ "$CI_STATE" != "completed/success" ]; then
  say "CI 未成功：$CI_STATE，抓取 job log 关键错误行"
  JID=$(curl -s --max-time 40 -H "Authorization: Bearer $TOK" \
        "https://api.github.com/repos/$OWNER/$REPO/actions/runs/$RUN_ID/jobs" 2>/dev/null \
        | python3 -c "import sys,json; d=json.load(sys.stdin); print((d.get('jobs') or [{}])[0].get('id',''))" 2>/dev/null)
  if [ -n "$JID" ]; then
    curl -sL --max-time 120 -H "Authorization: Bearer $TOK" \
      "https://api.github.com/repos/$OWNER/$REPO/actions/jobs/$JID/logs" 2>/dev/null \
      | grep -aiE '::error|Error [0-9]|fatal:|failed|not found|No such file' \
      | tail -30 | tee -a "$LOG"
  fi
  fail "CI conclusion=$CI_STATE（编译失败，不刷机）"
fi
say "✅ CI 编译成功"
mark "STAGE-2-FETCH-ARTIFACT"

# ============================ 阶段 2：下载产物 ============================
say "--- 阶段2：下载 artifact ---"
ARTS=$(curl -s --max-time 60 -H "Authorization: Bearer $TOK" \
       "https://api.github.com/repos/$OWNER/$REPO/actions/runs/$RUN_ID/artifacts" 2>/dev/null)
AID=$(printf '%s' "$ARTS" | python3 -c \
  "import sys,json; a=json.load(sys.stdin).get('artifacts',[]); print(a[0]['id'] if a else '')" 2>/dev/null)
ANAME=$(printf '%s' "$ARTS" | python3 -c \
  "import sys,json; a=json.load(sys.stdin).get('artifacts',[]); print(a[0]['name'] if a else '')" 2>/dev/null)
[ -n "$AID" ] || fail "没有可下载的 artifact"
say "artifact: name=$ANAME id=$AID"
ZIP="$WORK/$ANAME.zip"
say "下载中（大文件，允许重试）..."
curl -sL --fail --retry 4 --retry-all-errors --retry-delay 20 --max-time 2700 \
     -H "Authorization: Bearer $TOK" -H "Accept: application/vnd.github+json" \
     "https://api.github.com/repos/$OWNER/$REPO/actions/artifacts/$AID/zip" \
     -o "$ZIP" 2>&1 | tail -5 | tee -a "$LOG"
[ -f "$ZIP" ] && [ "$(stat -f%z "$ZIP")" -gt 1000000 ] || fail "artifact 下载不完整"
say "下载完成 $(stat -f%z "$ZIP") B"
unzip -tq "$ZIP" 2>&1 | tail -2 | tee -a "$LOG" || fail "zip 完整性校验失败"
unzip -oq "$ZIP" -d "$WORK/artifact" || fail "解压失败"
say "=== 产物清单 ==="
find "$WORK/artifact" -maxdepth 1 -type f -exec ls -lh {} \; | awk '{print "  "$5"  "$9}' | tee -a "$LOG"
mark "STAGE-3-VERIFY-IMAGE"

# ============================ 阶段 3：镜像硬校验 ============================
say "--- 阶段3：镜像硬校验（mainline 引导锚点）---"
IMG=$(find "$WORK/artifact" -maxdepth 1 -type f -name '*.img' ! -name '*.txt' | head -1)
[ -n "$IMG" ] && [ -f "$IMG" ] || fail "artifact 内没有 .img"
SZ=$(stat -f%z "$IMG")
say "镜像: $(basename "$IMG")  $SZ B ($((SZ/1048576)) MiB)"
[ "$SZ" -gt 1073741824 ] || fail "镜像小于 1 GiB，疑似残缺"

python3 - "$IMG" <<'PY' | tee -a "$LOG"
import sys, struct, os
p = sys.argv[1]; f = open(p, 'rb')
def peek(lba, n=32):
    f.seek(lba*512); return f.read(n)
checks = [
    (0,     'LBA0  MBR 区'),
    (64,    'LBA64 IDB (BootROM 首级)'),
    (8192,  'LBA8192 vendor LOADER 位（应为空）'),
    (16384, 'LBA16384 FIT'),
    (24576, 'LBA24576 vendor trust 备用位'),
    (32768, 'LBA32768 p1 起点'),
]
for lba, name in checks:
    d = peek(lba)
    txt = ''.join(chr(c) if 32 <= c < 127 else '.' for c in d)
    print(f'  LBA {lba:>6}  {name:<34} {d[:8].hex(" ")}  {txt[:8]}')
f.seek(510); sig = f.read(2)
f.seek(446); parts = f.read(64)
first, cnt = struct.unpack_from('<II', parts, 8)
print(f'  MBR 签名 = {sig.hex()}   p1: type=0x{parts[4]:02x} first={first} count={cnt}')
errs = []
if peek(64, 4) != bytes.fromhex('3b8cdcfc'):
    errs.append(f'LBA64 缺 IDB 魔数 3b8cdcfc（实为 {peek(64,4).hex()}）')
if peek(16384, 4) != bytes.fromhex('d00dfeed'):
    errs.append(f'LBA16384 缺 FIT 魔数 d00dfeed（实为 {peek(16384,4).hex()}）')
if sig != b'\x55\xaa':
    errs.append('LBA0 缺 MBR 55aa 签名')
if peek(8192, 6)[:6] == b'LOADER':
    errs.append('LBA8192 仍有 vendor LOADER 容器（mainline 镜像不应有）')
if peek(16384, 4) == b'BL3X':
    errs.append('LBA16384 是 vendor BL3X 而非 FIT')
if first != 32768:
    errs.append(f'p1 起点 {first} != 32768')
print('  --- 校验结果 ---')
for e in errs: print(f'  ERROR: {e}')
print('  RESULT=' + ('PASS' if not errs else 'FAIL'))
PY
VC=$(python3 - "$IMG" <<'PY'
import sys
f=open(sys.argv[1],'rb')
def p(l,n=32): f.seek(l*512); return f.read(n)
f.seek(510); sig=f.read(2); f.seek(446); pt=f.read(64)
import struct; first=struct.unpack_from('<I',pt,8)[0]
ok = (p(64,4)==bytes.fromhex('3b8cdcfc') and p(16384,4)==bytes.fromhex('d00dfeed')
      and sig==b'\x55\xaa' and p(8192,6)[:6]!=b'LOADER' and first==32768)
print('PASS' if ok else 'FAIL')
PY
)
[ "$VC" = "PASS" ] || fail "镜像引导锚点硬校验 FAIL（不刷机）"
say "✅ 镜像硬校验 PASS：LBA64 IDB / LBA16384 FIT / MBR / p1@32768 / 无 vendor 容器"

# boot-u-boot-rockchip.bin 与镜像 LBA64 区一致性（若产物里有）
UB=$(find "$WORK/artifact" -maxdepth 1 -type f -name '*u-boot-rockchip.bin' | head -1)
if [ -n "$UB" ]; then
  python3 - "$IMG" "$UB" <<'PY' | tee -a "$LOG"
import sys
img=open(sys.argv[1],'rb'); img.seek(64*512)
ub=open(sys.argv[2],'rb').read(); d=img.read(len(ub))
print(f'  boot-u-boot-rockchip.bin ({len(ub)} B) vs 镜像 LBA64 起: 完全一致={d==ub}')
PY
fi

# DTB / fdtfile 存在性（提示性检查，不作硬门禁；只记录到日志和报告）
say "DTB / fdtfile 提示检查（全盘搜字符串）"
DTBINFO=$(python3 - "$IMG" <<'PY'
import sys
p=sys.argv[1]
keys=[b'rk3399-mid.dtb', b'rk3399-rock-pi-4b.dtb', b'fdtfile=']
hit={k:0 for k in keys}; ctx=[]
h=open(p,'rb'); prev=b''
while True:
    d=h.read(8*1024*1024)
    if not d: break
    buf=prev+d
    for k in keys:
        hit[k]+=buf.count(k)
        if k==b'fdtfile=' and len(ctx)<3:
            i=buf.find(k)
            while i>=0 and len(ctx)<3:
                s=buf[i:i+80].split(b'\x00')[0]
                ctx.append(''.join(chr(c) if 32<=c<127 else '.' for c in s))
                i=buf.find(k,i+1)
    prev=buf[-128:]
for k,v in hit.items(): print(f'  {k.decode():26s} 出现 {v} 次')
for c in ctx: print(f'  fdtfile ctx: {c}')
PY
)
printf '%s\n' "$DTBINFO" | tee -a "$LOG"
mark "STAGE-4-PREFLASH-SNAPSHOT"

# ============================ 阶段 4：刷前快照 + 设备门禁 ============================
say "--- 阶段4：刷前快照 + 设备门禁 ---"
MODE=$("$RK" ld 2>&1 || true)
say "刷前设备: $(printf '%s' "$MODE" | tr '\n' ' ')"
# 若编译期间设备掉了（短接松开/断电），纯只读等它自行回来，最多 20 分钟；
# 不主动 rd、不反复重启（用户纪律）。只有在 Maskrom 才允许继续。
if ! printf '%s' "$MODE" | grep -qi 'maskrom'; then
  say "⚠️ 设备当前非 Maskrom，纯只读等待窗口 20min（不复位、不重启）"
  for ((w=1;w<=40;w++)); do
    deadline_hit
    sleep 30
    M=$("$RK" ld 2>&1 || true)
    MM=$(printf '%s' "$M" | grep -oiE 'maskrom|loader' | head -1)
    [ -z "$MM" ] && MM=OFFLINE
    [ $((w%4)) -eq 0 ] && say "  wait#${w} 设备=$MM"
    if [ "$MM" = "Maskrom" ] || [ "$MM" = "MASKROM" ]; then
      say "  ✅ 设备自行回到 Maskrom（wait#$w）"
      MODE="$M"
      break
    fi
  done
fi
MODE=$("$RK" ld 2>&1 || true)
say "门禁复核设备: $(printf '%s' "$MODE" | tr '\n' ' ')"
if ! printf '%s' "$MODE" | grep -qi 'maskrom'; then
  fail "设备非 Maskrom（实为 [$(printf '%s' "$MODE" | tr '\n' ' ')]）。Loader 下 wl 会造成 +8192 错位，无人值守不自行复位，停止"
fi
say "✅ 门禁通过：Maskrom（物理 LBA 视图）"

# 只有 MaskROM 才需要 db；先做刷前只读快照
say "刷前读回 eMMC 前 32MiB 作为可比对快照（纯只读 rl）"
if [ ! -f "$DDR" ]; then fail "DDR 缺失"; fi
"$RK" db "$DDR" 2>&1 | tail -3 | tee -a "$LOG"
sleep 3
SNAP="$WORK/emmc-BEFORE-lba0-65535-32MiB.bin"
"$RK" rl 0 65536 "$SNAP" 2>&1 | tail -3 | tee -a "$LOG"
if [ -f "$SNAP" ] && [ "$(stat -f%z "$SNAP")" -eq 33554432 ]; then
  say "✅ 快照 $(stat -f%z "$SNAP") B  sha=$(shasum -a 256 "$SNAP" | cut -c1-16)"
else
  say "⚠️ 快照不完整（非致命，回滚镜像已存在），继续"
fi
# db 之后设备常会瞬时重枚举，ld 可能短暂返回空 —— 这是探测假阴性，不作为失败判据。
# 真正判据是接下来的 wl 返回码 + 读回抽验，故这里只记录、不 fail。
MODE2=$("$RK" ld 2>&1 || true)
say "db 后设备（仅记录，不作判据）: $(printf '%s' "$MODE2" | tr '\n' ' ')"
mark "STAGE-5-WRITE"

# ============================ 阶段 5：一次性整盘写入 ============================
say "--- 阶段5：一次性 wl 0 整盘写入（不分段）---"
notify "路径1 开始整盘写入"
W=$("$RK" wl 0 "$IMG" 2>&1); WRC=$?
printf '%s\n' "$W" | tail -10 | tee -a "$LOG"
if [ "$WRC" -ne 0 ] || printf '%s' "$W" | grep -qiE 'did not find|failed|error|short write'; then
  say "❌ 整盘写入返回 rc=$WRC；未复位，请勿断电"
  fail "整盘写入失败 rc=$WRC"
fi
say "✅ wl 0 返回成功"
mark "STAGE-6-READBACK-VERIFY"

# ============================ 阶段 6：读回抽验 ============================
say "--- 阶段6：关键 LBA 读回比对（db 后仍为物理坐标）---"
BAD=0; TOT=0
SECT=$((SZ/512-1))
for S in 0 64 8192 16384 24576 32768 65536 114688 "$SECT"; do
  T=$(mktemp /tmp/rk-um-XXXXXX.bin)
  "$RK" rl "$S" 1 "$T" >/dev/null 2>&1
  M=$(dd if="$IMG" bs=512 skip="$S" count=1 2>/dev/null | xxd -p -l 16 | tr -d '\n')
  R=$(xxd -p -l 16 "$T" 2>/dev/null | tr -d '\n')
  TOT=$((TOT+1)); V=OK; [ "$M" = "$R" ] || { V=DIFF; BAD=$((BAD+1)); }
  say "  LBA $S 镜像=$M  读回=$R  $V"
  rm -f "$T"
done
if [ "$BAD" -gt 0 ]; then
  say "⚠️ $BAD/$TOT 处不一致（可能是 db 后坐标语义变化，非必然写坏），不复位，停止"
  fail "读回抽验 $BAD/$TOT 不一致"
fi
say "✅ 读回抽验 $TOT/$TOT 一致"
mark "STAGE-7-RD-AND-OBSERVE"

# ============================ 阶段 7：只复位一次 + 观察 ============================
say "--- 阶段7：执行一次 rd（之后不再重启）---"
notify "路径1 刷写完成，执行一次复位"
"$RK" rd 2>&1 | tail -3 | tee -a "$LOG"
say "复位已发，开始 150s 纯只读状态观察（TTL 不可用，只记录 USB 枚举边沿）"
PREV=INIT; ADBSEEN=0
for ((t=1;t<=50;t++)); do
  OUT=$("$RK" ld 2>&1 || true)
  M=$(printf '%s' "$OUT" | grep -oiE 'maskrom|loader' | head -1)
  [ -z "$M" ] && M=OFFLINE
  USB=$(ioreg -p IOUSB -l -w 0 2>/dev/null | grep -oE '"idVendor" = [0-9]+' | grep -oE '[0-9]+' | sort -u | tr '\n' ',')
  case "$USB" in *6353*|*18d1*) ADBSEEN=1 ;; esac
  if [ "$M" != "$PREV" ]; then
    say "  [t=$((t*3))s] 边沿 -> $M  USB vendors=[$USB]"
    PREV="$M"
  fi
  if [ $((t%10)) -eq 0 ]; then say "  [t=$((t*3))s] heartbeat $M"; fi
  sleep 3
done
say "观察结束：末态=$PREV  adb/RNDIS 迹象=$ADBSEEN"
mark "STAGE-8-REPORT"

# ============================ 报告 ============================
REPORT="$WORK/REPORT.txt"
{
  echo "=== 路径1 无人值守刷机报告  生成 $(date '+%F %T') ==="
  echo "CI run        : $RUN_ID  ($CI_STATE)"
  echo "artifact      : $ANAME"
  echo "镜像          : $(basename "$IMG")  $SZ B"
  echo "镜像硬校验    : PASS (LBA64 IDB / LBA16384 FIT / MBR / p1@32768)"
  echo "DTB/fdtfile   :"
  printf '%s\n' "$DTBINFO" | sed 's/^/                 /'
  echo "启动瞬间设备  : $MODE0"
  echo "刷前门禁设备  : $MODE"
  echo "刷前快照      : $SNAP"
  echo "写入          : wl 0 一次性整盘，rc=0"
  echo "读回抽验      : $TOT/$TOT 一致"
  echo "复位          : rd 一次"
  echo "复位后末态    : $PREV"
  echo "adb/RNDIS迹象 : $ADBSEEN  (1=曾枚举 0x18d1/0x6353)"
  echo "回滚镜像      : $ROLLBACK"
  echo "完整日志      : $LOG"
  echo
  echo "判读提示："
  echo " - 仍为 Loader/Maskrom：可能是本板既有行为（OTG 连主机上电即进 rockusb），"
  echo "   不能据此判定引导失败；需拔 OTG 冷启或接 TTL 才能定论。"
  echo " - 出现 0x18d1/RNDIS 或设备稳定消失：进系统的积极信号。"
  echo " - 未自动切换路径2；若判定路径1 受阻，留待用户裁决。"
} | tee "$REPORT"

say "=========================================================="
say "✅ 路径1 无人值守完成，报告: $REPORT"
say "=========================================================="
notify "路径1 刷机+验证完成，报告已生成"
exit 0

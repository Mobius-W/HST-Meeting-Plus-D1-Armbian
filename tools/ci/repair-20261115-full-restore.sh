#!/usr/bin/env bash
# 2026-11-15 19:3x  RK3399 mid 一次性整盘恢复（读盘诊断后的修复）
#
# 诊断依据（rescue/readback-20261115-1926/emmc-lba0-65535-32MiB.bin）：
#   * 读回 LBA64 = 3b8cdcfc (IDB 在正确位置)
#   * 读回 LBA16384/18432/20480/22528 = "LOADER  " (== armbian-ci/boot-uboot.img 前 4K)
#   * 读回 LBA24576/28672 = "BL3X ... ec000300" (== armbian-ci/boot-trust.bin 3 段)
#   * 读回 LBA8192 / LBA32768 / LBA65536 全零
#   * 权威表 + TTL(11-14)：uboot@8192(0x2000)、trust@16384(0x4000)、resource@32768
#   => 盘上引导区被整体 +8192 扇区错位写过；TTL 的 "No find bl30.bin/bl32.bin"
#      与 "该读 trust 的位置放着 uboot / 3 段 trust" 完全吻合。
#   => 局部 wl 16384 trust.img 会覆盖 uboot 且修不到 24576，禁止。
#   => 整盘 wl 0 写回 11-10 已校验原厂镜像，可一次恢复全部物理布局，绕过坐标争议。
#
# 依据 11-11 19:21 boot_completed=1 的已验证路径：wl 0 一次写完 -> 抽验 -> ul 补 IDB。
# 本脚本不执行 rd（复位），保留下载模式以便继续校验/回滚。
set -uo pipefail

ROOT="/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup"
RK="$ROOT/tools/rkdeveloptool/rkdeveloptool"
DDR="/Users/wcg/Downloads/RK3399/rk3399_loader_v1.30.130.bin"
IMG="$ROOT/rescue/rk3399-mid-emmc-full-20261110.img"
IDB="$ROOT/rescue/idb-lba64-460sec-20261111.bin"
LOG="$ROOT/log/repair-20261115-$(date +%H%M%S).log"
mkdir -p "$ROOT/log"

say() { printf '[%s] %s\n' "$(date '+%F %T')" "$*" | tee -a "$LOG"; }

say "========== FULL RESTORE START =========="
say "image  : $IMG"
say "size   : $(stat -f%z "$IMG") B"
say "md5    : $(md5 -q "$IMG")"

OUT=$("$RK" ld 2>&1); LDRC=$?
say "ld before: $OUT (rc=$LDRC)"
if ! printf '%s' "$OUT" | grep -q '0x330c'; then
  say "ABORT: device not in download mode, NOTHING WRITTEN"; exit 1
fi
say "NOTE: DDR loader already downloaded at 19:27 (db rc=0), skip duplicate db"

# ---------- 1. 一次性整盘写入 ----------
say ">>> wl 0 <7.2GiB> START (single pass, do NOT unplug)"
W=$("$RK" wl 0 "$IMG" 2>&1); WRC=$?
printf '%s\n' "$W" | tail -5 | tee -a "$LOG"
say "wl rc=$WRC"
if [ "$WRC" -ne 0 ] || printf '%s' "$W" | grep -qiE 'did not find|failed|error'; then
  say "ABORT: full write failed. No reset, no IDB write. Device stays in download mode."
  exit 2
fi
say ">>> wl 0 DONE"

# ---------- 2. 关键扇区抽验（与镜像逐字节比对） ----------
say "--- verify sampled LBAs against image ---"
python3 - "$RK" "$IMG" <<'PY' | tee -a "$LOG"
import sys,subprocess,tempfile,os
rk,img=sys.argv[1],sys.argv[2]
f=open(img,'rb')
ok=0
for s in [0,1,64,1024,8192,16384,24576,32768,65536,114688,802816]:
    p=tempfile.mktemp(prefix='rk-v-',suffix='.bin')
    r=subprocess.run([rk,'rl',str(s),'1',p],capture_output=True)
    got=open(p,'rb').read()[:512] if os.path.exists(p) else b''
    os.unlink(p) if os.path.exists(p) else None
    f.seek(s*512); want=f.read(512)
    same=(got==want)
    ok+=same
    print(f'  LBA {s:7d} {"OK" if same else "MISMATCH"}  img={want[:8].hex()} rb={got[:8].hex()}')
print(f'VERIFY {ok}/11 sampled sectors byte-identical')
PY

# ---------- 3. 补写首级 IDB（全盘镜像 LBA64 是全零） ----------
say "--- ul: restore IDB at user LBA64 ---"
U=$("$RK" ul "$DDR" 2>&1); URC=$?
printf '%s\n' "$U" | tail -5 | tee -a "$LOG"
say "ul rc=$URC"

V=$(mktemp /tmp/rk-idb-v-XXXXXX.bin)
"$RK" rl 64 460 "$V" >/dev/null 2>&1
if cmp -s "$V" "$IDB"; then say "IDB VERIFY PASS: LBA64..523 == idb-lba64-460sec-20261111.bin";
else say "IDB VERIFY FAIL (check manually)"; fi
rm -f "$V"

# ---------- 4. 收尾：不复位 ----------
say "final ld: $("$RK" ld 2>&1 | tr '\n' ' ')"
say "========== DONE. NO RESET (rd) PERFORMED =========="
say "log: $LOG"

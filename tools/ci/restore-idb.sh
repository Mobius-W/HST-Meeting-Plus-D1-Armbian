#!/bin/bash
# 恢复 RK3399 首级 IDB 到 eMMC user 区 LBA64（Rockchip 标准救砖）
#
# 实测结论（2026-11-11 14:25–14:28）：
#   * 纯 MaskROM 下直接 `ul` 会失败：BootROM 的 WRITE_LBA 被拒（CSW status=1），
#     报 "Upgrading loader failed!"。必须先 `db` 下载 DDR loader 到 RAM 完成 eMMC 初始化。
#   * `db` 后 `ld` 仍标注 Maskrom（PID 0x330c 不变），但 `ul` 的 WRITE_LBA 会成功。
#   * `ul` 写入 LBA64 起 460 扇区（rk3399_loader_v1.30.130.bin 打包的 IDB），
#     不碰 LBA0 主 PARM、不碰 LBA1024+ 的 8 份 PARM 备份。
#   * 复位后设备由 `Maskrom` 变 `Loader`：BootROM 已能加载首级 IDB。
#
# !!! 坐标系陷阱 !!!
#   `rd` 复位后若 `ld` 标注变为 Loader，则 `rl` / `wl` 的 LBA 视图整体偏移 8192 扇区
#   （逻辑 LBA x == 物理 user LBA x+8192）。此时执行 `wl 0 <image>` 会把镜像写到
#   物理 LBA8192，破坏原厂布局。整盘写入前必须确认 `ld` 标注为 Maskrom（db 后），
#   必要时先 `rd 3` 回 MaskROM 再 `db`。
#
# 任何整盘 `wl 0` 都会覆盖 LBA64 的 IDB ⇒ 刷完必须重新执行本脚本，否则回 MaskROM。

set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
RK="$ROOT/tools/rkdeveloptool/rkdeveloptool"
LDR="/Users/wcg/Downloads/RK3399/rk3399_loader_v1.30.130.bin"
IDB="$ROOT/rescue/idb-lba64-460sec-20261111.bin"
LOG="$ROOT/log/restore-idb-$(date +%Y%m%d-%H%M%S).log"

exec > >(tee "$LOG") 2>&1
echo "=== $(date '+%F %T') restore IDB ==="
echo "device before db:"
"$RK" ld 2>&1

echo "--- db (RAM only) ---"
"$RK" db "$LDR" 2>&1 || { echo "db FAILED, abort (no write)"; exit 1; }
sleep 2

echo "--- ul (write IDB to user LBA64) ---"
UL_OUT=$("$RK" ul "$LDR" 2>&1)
printf '%s\n' "$UL_OUT"
if ! printf '%s' "$UL_OUT" | grep -q 'succeeded'; then
  echo "ul FAILED, abort"; exit 1
fi

echo "--- verify (compare 460 sectors at LBA64) ---"
F=$(mktemp /tmp/rk-idb-verify-XXXXXX.bin)
if "$RK" rl 64 460 "$F" >/dev/null 2>&1 && cmp -s "$F" "$IDB"; then
  echo "VERIFY PASS: LBA64..523 == $IDB"
else
  echo "VERIFY FAIL: 读回与基准不一致（注意：若已复位进 Loader 模式，LBA 视图会偏移 8192）"
fi
rm -f "$F"

echo "--- no reset performed ---"
"$RK" ld 2>&1
echo "log: $LOG"

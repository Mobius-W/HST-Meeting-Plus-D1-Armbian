#!/usr/bin/env python3
# 判定：ocp=1 到底是「OCP 故障关断」还是「nSLEEP 休眠高阻」？
#
# 关键怀疑（读驱动源码得出）：
#   __hr8833_stop() 末尾 gpiod_set_value(h->sleep, 1) → DTS ACTIVE_LOW → 物理低 = 休眠，
#   并把 sleep_state 置 true。
#   而 __hr8833_vendor_gpio() 只在 sleep_state==true 时才写 sleep=0 唤醒。
#   若 sleep_state 已是 false（工作态），vendor ioctl 不碰 sleep —— 保持上次状态。
#   ⇒ 一旦经历过 STOP，物理 sleep 停在低（休眠），之后 vendor 方向指令全在休眠态下发。
#
# 判据（AT8833 规格书）：
#   nSLEEP 低 = 休眠，输出高阻；此时测 OCP-DET 应无故障信号（高阻，靠上拉读高）
#   OCP 真触发 = nFAULT 低 + ocp-det 低
# 所以：休眠态下 ocp-det 读「高」= 无故障；读「低」= 真过流。
# 当前观测 FWD 时 ocp-det=hi（无故障）、REV/STOP 时 ocp-det=lo —— 需要用受控实验区分。

import os, time, fcntl

DEV = "/sys/class/misc/hr8833/device"
FWD, REV, STOP = 0x40046d18, 0x40046d19, 0x40046d1a


def dbg():
    out = {}
    txt = open("/sys/kernel/debug/gpio").read()
    in2 = False
    for line in txt.splitlines():
        s = line.strip()
        if s.startswith("gpiochip2"):
            in2 = True; continue
        if s.startswith("gpiochip"):
            in2 = False; continue
        if not in2 or not s.startswith("gpio-"):
            continue
        try:
            num = int(s.split()[0].split("-")[1])
        except Exception:
            continue
        if num not in (2, 3, 4, 5):
            continue
        try:
            o = s.index("("); c = s.index(")")
            name = s[o + 1:c].strip().strip("|").strip()
        except ValueError:
            continue
        tail = s[c + 1:].split()
        out[name] = (tail[0] if tail else "?", tail[1] if len(tail) > 1 else "?",
                     " ".join(tail[2:]))
    return out


def ocp():
    return int(open(f"{DEV}/ocp").read().strip())


def slp_state():
    return int(open(f"{DEV}/sleep_state").read().strip())


def ioctl(cmd):
    fd = os.open("/dev/hr8833", os.O_RDWR)
    try:
        fcntl.ioctl(fd, cmd, 0)
    finally:
        os.close(fd)


def probe(tag, settle=1.0):
    time.sleep(settle)
    l = dbg()
    print(f"  {tag:28s} sleep={l.get('sleep',('','',''))[1]:2s} "
          f"ain1={l.get('ain1',('','',''))[1]:2s} ain2={l.get('ain2',('','',''))[1]:2s} "
          f"ocp-det={l.get('ocp-det',('','',''))[1]:2s} ocp={ocp()} sleep_state={slp_state()}")


def main():
    print("=== A. 冷启动序列：开机后第一次就发 FWD（从未经历过 STOP）===")
    ioctl(FWD)
    probe("FWD (cold, first ever)")

    print()
    print("=== B. 经历一次 STOP 之后再发 FWD ===")
    ioctl(STOP)
    probe("STOP")
    ioctl(FWD)
    probe("FWD (after STOP)")

    print()
    print("=== C. 用 speed 接口（走 __hr8833_start，会正确唤醒）===")
    with open(f"{DEV}/speed", "w") as f:
        f.write("50")
    probe("speed=50 (start path)")
    with open(f"{DEV}/speed", "w") as f:
        f.write("0")
    probe("speed=0 (stop path)")

    print()
    print("=== D. 强制 sleep_state=0 后发 vendor FWD ===")
    with open(f"{DEV}/sleep_state", "w") as f:
        f.write("0")
    probe("sleep_state=0")
    ioctl(FWD)
    probe("vendor FWD after sleep=0")

    print()
    print("=== E. ocp 是否随时间自行恢复（1.9ms tOCP 重试 vs 锁存）===")
    ioctl(REV)
    for t in (0.05, 0.2, 0.5, 1.0, 2.0, 4.0):
        time.sleep(t if t == 0.05 else t - 0)
        l = dbg()
        print(f"  t+{t:4.2f}s ocp-det={l.get('ocp-det',('','',''))[1]:2s} ocp={ocp()}")

    print()
    print("=== 判读 ===")
    print("  ocp-det=hi + ocp=0  => 无故障（可能休眠高阻或正常驱动）")
    print("  ocp-det=lo + ocp=1  => 真过流/过温关断")
    print("  若 B 比 A 差 => vendor ioctl 在 STOP 后停在休眠态，是驱动 bug")


if __name__ == "__main__":
    main()

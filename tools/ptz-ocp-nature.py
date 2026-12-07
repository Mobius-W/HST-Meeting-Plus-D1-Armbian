#!/usr/bin/env python3
# 判别：ocp=1 是真过流关断，还是 PWM 运行期的正常伴生现象？
#
# 已观测事实（2026-12-07 上板）：
#   A. 冷启动 vendor FWD          -> AIN lo/lo, ocp-det hi, ocp=0
#   B. STOP 后 vendor FWD         -> AIN lo/lo, ocp-det hi, ocp=0
#   C. speed=50 (PWM start path)  -> AIN lo/lo, ocp-det lo, ocp=1
#   E. vendor REV 持续            -> ocp-det lo, ocp=1（锁存，4s 不恢复）
#
# 疑点：vendor ioctl 之后 AIN 全 lo/lo，说明方向被冲掉了（PWM/hrtimer 在跑？
#       还是 __hr8833_stop 的 idle 覆盖了？）。
#
# 本脚本判别三件事：
#   1. 发 speed 后 AIN 是否真的在翻转（PWM 在跑）—— 高速采样
#   2. ocp=1 是否只在 PWM 运行期出现，停止后是否消失
#   3. 纯静态方向（绕过 PWM）下 ocp 是否恒 0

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
        out[name] = (tail[0] if tail else "?", tail[1] if len(tail) > 1 else "?")
    return out


def snap():
    l = dbg()
    return (l.get("ain1", ("", "?"))[1], l.get("ain2", ("", "?"))[1],
            l.get("sleep", ("", "?"))[1], l.get("ocp-det", ("", "?"))[1])


def ocp():
    return int(open(f"{DEV}/ocp").read().strip())


def ioctl(cmd):
    fd = os.open("/dev/hr8833", os.O_RDWR)
    try:
        fcntl.ioctl(fd, cmd, 0)
    finally:
        os.close(fd)


def main():
    print("=== 1. speed=50 运行期：高速采样 AIN 是否在翻转 + ocp 时序 ===")
    with open(f"{DEV}/speed", "w") as f:
        f.write("50")
    a1s, a2s, ocs = [], [], []
    t0 = time.time()
    while time.time() - t0 < 1.5:
        a1, a2, sl, od = snap()
        a1s.append(a1); a2s.append(a2); ocs.append(od)
        time.sleep(0.005)
    print(f"  样本数={len(a1s)}  AIN1 hi占比={a1s.count('hi')}/{len(a1s)}  "
          f"AIN2 hi占比={a2s.count('hi')}/{len(a2s)}")
    print(f"  ocp-det hi占比={ocs.count('hi')}/{len(ocs)}")
    print(f"  当前 ocp={ocp()}")
    with open(f"{DEV}/speed", "w") as f:
        f.write("0")
    time.sleep(0.3)
    print(f"  speed=0 后: AIN={snap()[:2]} ocp-det={snap()[3]} ocp={ocp()}")

    print()
    print("=== 2. 纯静态方向（vendor ioctl），采样看 AIN 是否被冲掉 ===")
    ioctl(FWD)
    for i in range(8):
        time.sleep(0.05)
        a1, a2, sl, od = snap()
        print(f"  +{0.05*(i+1):.2f}s AIN1={a1} AIN2={a2} sleep={sl} ocp-det={od} ocp={ocp()}")

    print()
    print("=== 3. 静态方向下 ocp 是否恒 0（关键判据）===")
    ioctl(STOP); time.sleep(0.2)
    ioctl(FWD);  time.sleep(1.0)
    print(f"  FWD 静态 1s 后: ocp={ocp()} ocp-det={snap()[3]}")
    ioctl(REV);  time.sleep(1.0)
    print(f"  REV 静态 1s 后: ocp={ocp()} ocp-det={snap()[3]}")
    ioctl(STOP); time.sleep(0.3)

    print()
    print("=== 4. 判读 ===")
    print("  若 speed 运行期 AIN 在翻转且 ocp=1，而静态方向 ocp=0")
    print("    => OCP 与 PWM/带电驱动相关，不是静态短路；需查 PWM 频率/占空比或负载启动浪涌")
    print("  若静态方向也 ocp=1")
    print("    => 真负载侧故障，软件无解")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
# 验证「PWM hrtimer 冲掉 vendor 静态方向」机制。
#
# 源码依据（0001-misc-add-rk3399-drivers.patch）：
#   hr8833_pwm_fn():  if (!h->running || h->speed == 0) { hr8833_pins_idle(h); return NORESTART; }
#   __hr8833_vendor_gpio(): 只写 ain1/ain2 + 按需唤醒 sleep，**不碰 running/speed**
#   __hr8833_stop(): hrtimer_cancel() 之后又 pins_idle()，并把 sleep 置休眠
#
# 推断：一旦 speed 接口启动过 PWM（running=true），hrtimer 持续在跑；
#       之后任何 vendor ioctl 写的方向都会在下一个 tick 被 pins_idle() 冲成 lo/lo。
#       而 PWM 的 on/off 相位与静态方向打架 => 桥臂短时直通 => 触发 OCP。
#
# 判据：
#   A. 开机后【从未用过 speed】，直接 vendor FWD -> AIN 应稳定保持 hi/lo，ocp=0
#   B. 用过 speed 之后再 vendor FWD -> AIN 会在 ~1 个 PWM 周期内被冲成 lo/lo
#   C. speed 停止后（hrtimer 已 NORESTART），vendor 方向应又能保持

import os, time, fcntl

DEV = "/sys/class/misc/hr8833/device"
STOP, FWD, REV = 0x40046d18, 0x40046d19, 0x40046d1a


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
        out[name] = tail[1] if len(tail) > 1 else "?"
    return out


def ocp():
    return int(open(f"{DEV}/ocp").read().strip())


def spd():
    try:
        return int(open(f"{DEV}/speed").read().strip())
    except Exception:
        return -1


def ioctl(cmd):
    fd = os.open("/dev/hr8833", os.O_RDWR)
    try:
        fcntl.ioctl(fd, cmd, 0)
    finally:
        os.close(fd)


def watch(tag, cmd, seconds=1.0, expect=None):
    ioctl(cmd)
    l0 = dbg()
    print(f"  {tag}: 立即 AIN1={l0.get('ain1')} AIN2={l0.get('ain2')} ocp={ocp()} speed={spd()}")
    flips = 0
    prev = (l0.get("ain1"), l0.get("ain2"))
    t0 = time.time()
    while time.time() - t0 < seconds:
        time.sleep(0.01)
        l = dbg()
        cur = (l.get("ain1"), l.get("ain2"))
        if cur != prev:
            flips += 1
            prev = cur
    l = dbg()
    final = (l.get("ain1"), l.get("ain2"))
    print(f"     {seconds}s 后 AIN1={final[0]} AIN2={final[1]} ocp-det={l.get('ocp-det')} ocp={ocp()} "
          f"变化次数={flips}")
    if expect:
        ok = (final == expect)
        print(f"     期望 {expect} -> {'保持' if ok else '被冲掉/改变'}")
    return final


def main():
    print("=== 当前 speed（PWM 是否在跑）===")
    print(f"  speed={spd()}")

    print()
    print("=== A. 先确保 PWM 已停：speed=0 ===")
    with open(f"{DEV}/speed", "w") as f:
        f.write("0")
    time.sleep(0.5)
    print(f"  speed={spd()}")
    watch("vendor FWD (PWM 停)", FWD, 1.0, expect=("hi", "lo"))

    print()
    print("=== B. 启动 PWM(speed=50)，再发 vendor FWD ===")
    with open(f"{DEV}/speed", "w") as f:
        f.write("50")
    time.sleep(0.3)
    print(f"  speed={spd()} (PWM 运行中)")
    watch("vendor FWD (PWM 运行中)", FWD, 1.0, expect=("hi", "lo"))

    print()
    print("=== C. 停 PWM 后再发 vendor FWD ===")
    with open(f"{DEV}/speed", "w") as f:
        f.write("0")
    time.sleep(0.5)
    print(f"  speed={spd()}")
    watch("vendor FWD (PWM 已停)", FWD, 1.0, expect=("hi", "lo"))

    print()
    print("=== D. REV 同样测（之前 REV 触发 ocp=1）===")
    with open(f"{DEV}/speed", "w") as f:
        f.write("0")
    time.sleep(0.4)
    watch("vendor REV (PWM 停)", REV, 1.0, expect=("lo", "hi"))

    print()
    print("=== 判读 ===")
    print("  B 被冲掉而 A/C 保持 => hrtimer 是元凶，vendor 路径必须关掉 PWM")
    print("  A/B/C 都被冲掉      => 另有机制（stop_work 自动停机？）")
    print("  全部保持且 REV ocp=0 => 之前 REV 的 ocp=1 是 PWM 干扰所致，非硬件")


if __name__ == "__main__":
    main()

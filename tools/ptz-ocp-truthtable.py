#!/usr/bin/env python3
# 干净单变量实验：物理 sleep 电平 × AIN 组合 → ocp 真值表。
#
# 目的：确定 nSLEEP 极性到底是不是根因，以及 OCP 到底在哪个状态下触发。
#
# 方法：
#   - 用 gpio 字符设备 (/dev/gpiochipN, offset) 直接写物理电平，绕开 gpiolib ACTIVE_LOW 反转
#     ——但 hr8833 驱动已占用 gpio2 line 2/3/4，字符设备会 EBUSY。
#   - 所以改用驱动的 sysfs 接口语义 + 事后读 debugfs 物理电平，把「驱动语义」与
#     「物理电平」分别记录下来，再交叉判读。
#
# 判据（AT8833 规格书）：
#   nSLEEP 低 = 休眠（输出高阻）；高 = 工作
#   OCP 触发 = 过流/过温，输出级关断，nFAULT 低

import os, sys, time, fcntl, struct

DEV = "/sys/class/misc/hr8833/device"
GPIOCHIP = "/sys/kernel/debug/gpio"

# 原厂 ioctl：magic 'm'(0x6d), nr 0x18/0x19/0x1a
FWD, REV, STOP = 0x40046d18, 0x40046d19, 0x40046d1a


def debugfs_levels():
    """读 debugfs，返回 {name: (direction, level, flags)}"""
    out = {}
    try:
        txt = open(GPIOCHIP).read()
    except OSError:
        return out
    in_chip2 = False
    for line in txt.splitlines():
        s = line.strip()
        if s.startswith("gpiochip2"):
            in_chip2 = True
            continue
        if s.startswith("gpiochip") and not s.startswith("gpiochip2"):
            in_chip2 = False
            continue
        if not in_chip2 or not s.startswith("gpio-"):
            continue
        parts = s.split()
        # gpio-2   (                    |ain1                ) out hi ACTIVE LOW
        try:
            num = int(parts[0].split("-")[1])
        except Exception:
            continue
        if num not in (2, 3, 4, 5):
            continue
        # 名字在括号里：形如 "|ain1" 或 "(|ain1"，取最后一个 ) 前的 token
        try:
            close = s.index(")")
            open_ = s.index("(")
            name = s[open_ + 1:close].strip().strip("|").strip()
        except ValueError:
            continue
        # ")" 之后是 direction level flags
        tail = s[close + 1:].split()
        if not tail:
            continue
        direction = tail[0]
        level = tail[1] if len(tail) > 1 else "?"
        flags = " ".join(tail[2:])
        out[name] = (direction, level, flags)
    return out


def set_sleep_via_sysfs(v):
    """驱动语义：1=休眠 0=工作。经 DTS ACTIVE_LOW 反转后物理电平相反。"""
    with open(f"{DEV}/sleep_state", "w") as f:
        f.write(str(v))


def set_ain(v1, v2):
    """用驱动 ioctl 设 A 桥方向（AIN 是 ACTIVE_HIGH，不被反转）。"""
    fd = os.open("/dev/hr8833", os.O_RDWR)
    cmd = {(0, 0): STOP, (1, 0): FWD, (0, 1): REV}[(v1, v2)]
    fcntl.ioctl(fd, cmd, 0)
    os.close(fd)


def ocp():
    try:
        return int(open(f"{DEV}/ocp").read().strip())
    except Exception:
        return -1


def main():
    print("=== 前提检查 ===")
    lv = debugfs_levels()
    for k in ("ain1", "ain2", "sleep", "ocp-det"):
        print(f"  {k:8s} {lv.get(k, 'N/A')}")
    print(f"  ocp(sysfs) = {ocp()}")

    rows = []
    # 单变量：sleep 驱动语义 0/1 × AIN 三种组合
    for sleep_v in (0, 1):
        set_sleep_via_sysfs(sleep_v)
        time.sleep(0.4)
        for label, (a1, a2) in (("STOP", (0, 0)), ("FWD", (1, 0)), ("REV", (0, 1))):
            set_ain(a1, a2)
            time.sleep(0.8)          # 给 OCP 锁存/恢复留时间
            o1 = ocp()
            lv = debugfs_levels()
            sl = lv.get("sleep", ("", "?", ""))[1]
            ocpdet = lv.get("ocp-det", ("", "?", ""))[1]
            rows.append((sleep_v, label, sl, ocpdet, o1))
            print(f"  sleep_state={sleep_v}  {label}  物理sleep={sl:2s}  ocp-det={ocpdet:2s}  ocp={o1}")
        # 回到 stop，避免带着方向进入下一轮
        set_ain(0, 0)
        time.sleep(0.3)

    print()
    print("=== 判读 ===")
    hi = [r for r in rows if r[2] == "hi"]
    lo = [r for r in rows if r[2] == "lo"]
    print(f"  物理 sleep=hi（工作态）时 ocp=1 的个数: {sum(1 for r in hi if r[4]==1)} / {len(hi)}")
    print(f"  物理 sleep=lo（休眠态）时 ocp=1 的个数: {sum(1 for r in lo if r[4]==1)} / {len(lo)}")
    if hi and all(r[4] == 0 for r in hi if r[1] == "FWD"):
        print("  => FWD 在物理 sleep=hi 下 ocp=0；若 sleep=lo 下 ocp=1，则 DTS ACTIVE_LOW 极性反了是根因")
    if all(r[4] == 1 for r in rows):
        print("  => 全组合都 ocp=1，与 sleep 极性无关，回到硬件/负载侧")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""冷却状态下重测 FWD/REV/STOP，确认 OCP 是否随温度消失。"""
import os, time, fcntl

FD = os.open("/dev/hr8833", os.O_RDWR)


def dbg():
    o = {}
    txt = open("/sys/kernel/debug/gpio").read()
    in2 = False
    for l in txt.splitlines():
        s = l.strip()
        if s.startswith("gpiochip2"):
            in2 = True
            continue
        if s.startswith("gpiochip"):
            in2 = False
            continue
        if not in2 or not s.startswith("gpio-"):
            continue
        try:
            n = int(s.split()[0].split("-")[1])
        except Exception:
            continue
        if n not in (2, 3, 4, 5):
            continue
        try:
            a = s.index("(")
            b = s.index(")")
            nm = s[a + 1:b].strip().strip("|").strip()
        except ValueError:
            continue
        t = s[b + 1:].split()
        o[nm] = t[1] if len(t) > 1 else "?"
    return o


def read(p):
    try:
        return open(p).read().strip()
    except Exception:
        return "?"


for name, cmd in (("FWD", 0x40046d19), ("REV", 0x40046d1a), ("STOP", 0x40046d18)):
    fcntl.ioctl(FD, cmd, 0)
    time.sleep(1.5)
    d = dbg()
    print(f"  {name}: AIN1={d.get('ain1')} AIN2={d.get('ain2')} "
          f"sleep={d.get('sleep')} ocp-det={d.get('ocp-det')} "
          f"ocp={read('/sys/class/misc/hr8833/device/ocp')} "
          f"ntc={read('/sys/class/hwmon/hwmon5/temp1_input')}")
    time.sleep(0.5)

os.close(FD)

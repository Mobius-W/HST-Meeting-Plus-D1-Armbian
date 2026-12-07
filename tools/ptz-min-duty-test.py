#!/usr/bin/env python3
"""极限低占空比 + 极短脉冲测试，排除启动浪涌假设。
若连最小占空比/最短脉冲都 OCP，则是硬故障（H 桥或负载），软件无解。"""
import os, time, fcntl

DEV = "/sys/class/misc/hr8833/device"
FD = os.open("/dev/hr8833", os.O_RDWR)


def ocp():
    return open(DEV + "/ocp").read().strip()


def ain():
    t = open("/sys/kernel/debug/gpio").read()
    d = {}
    for l in t.splitlines():
        s = l.strip()
        if not s.startswith("gpio-"):
            continue
        try:
            n = int(s.split()[0].split("-")[1])
        except Exception:
            continue
        if n not in (2, 3, 5):
            continue
        try:
            a = s.index("("); b = s.index(")")
            nm = s[a + 1:b].strip().strip("|").strip()
        except ValueError:
            continue
        tt = s[b + 1:].split()
        d[nm] = tt[1] if len(tt) > 1 else "?"
    return d


print("=== speed=1（最小占空比）50ms ===")
with open(DEV + "/speed", "w") as f:
    f.write("1")
time.sleep(0.05)
print(f"  ocp={ocp()}  AIN={ain().get('ain1')}/{ain().get('ain2')}")
with open(DEV + "/speed", "w") as f:
    f.write("0")
time.sleep(0.3)
print(f"  停止后 ocp={ocp()}")

print()
print("=== vendor FWD 仅 20ms（极短脉冲）===")
fcntl.ioctl(FD, 0x40046d19, 0)
time.sleep(0.02)
print(f"  ocp={ocp()}  AIN={ain().get('ain1')}/{ain().get('ain2')}")
fcntl.ioctl(FD, 0x40046d18, 0)
time.sleep(0.3)
print(f"  停止后 ocp={ocp()}")

print()
print("=== 连续 10 次 FWD 50ms，看是否每次都 OCP ===")
fails = 0
for i in range(10):
    fcntl.ioctl(FD, 0x40046d19, 0)
    time.sleep(0.05)
    if ocp() == "1":
        fails += 1
    fcntl.ioctl(FD, 0x40046d18, 0)
    time.sleep(0.1)
print(f"  10 次中 OCP 触发 {fails} 次")

os.close(FD)

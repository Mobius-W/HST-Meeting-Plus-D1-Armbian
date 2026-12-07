#!/usr/bin/env bash
# 决定性验证：绕过 gpiolib ACTIVE_LOW 反转，直接写物理电平，判 nSLEEP 极性。
#
# 背景：DTS 写 sleep-gpios = <&gpio2 RK_PA4 GPIO_ACTIVE_LOW>（照抄 vendor flag=0x01），
#       但原厂驱动反汇编证据是「sleep 写 1，active_low 不生效」。
#       gpiolib 会反转 → 驱动写逻辑 0(工作) → 物理低 → 芯片休眠。
#
# 用法：bash /tmp/hr8833-polarity-test.sh
# 判据：A 桥给方向(ain1=hi/ain2=lo)后，物理 sleep=HIGH 时 ocp 是否不再锁死。

set -u
CHIP=gpiochip2
DEV=/sys/class/misc/hr8833/device

raw() { # $1 = consumer gpio number (2..5)
	grep -E "^ gpio-$1 " /sys/kernel/debug/gpio | head -1 | awk '{print $NF, $(NF-1)}'
}
show() {
	echo "  ain1=$(raw 2) | ain2=$(raw 3) | sleep=$(raw 4) | ocp-det=$(raw 5)"
}

setphys() { # $1=consumer num  $2=0/1 物理电平；用 gpiomon 之外的路径：直接 set value 会被反转，
             # 所以用 sysfs 的 "value" 文件（gpiolib 语义）和 debugfs 双路对照
	echo "$2" > /sys/class/gpio/gpio$1/value 2>/dev/null || echo "    (write gpio$1 failed)"
}

echo "=== [0] 停掉 netplan 对 wlan0 的无关服务不影响；先确认驱动在 ==="
echo "  sleep_state=$(cat $DEV/sleep_state 2>/dev/null)  ocp=$(cat $DEV/ocp 2>/dev/null)"
show

echo
echo "=== [1] 用 sysfs sleep_state=0（驱动语义：工作）→ 看物理电平 ==="
echo 0 > $DEV/sleep_state
sleep 0.3
echo -n "  sleep_state=0 -> "; show
echo "  预期(若极性反了)：物理 sleep = lo（= 休眠态）"

echo
echo "=== [2] 用 sysfs sleep_state=1（驱动语义：休眠）→ 看物理电平 ==="
echo 1 > $DEV/sleep_state
sleep 0.3
echo -n "  sleep_state=1 -> "; show
echo "  预期(若极性反了)：物理 sleep = hi（= 工作态）——与语义完全相反"

echo
echo "=== [3] 强制物理 sleep = 工作态（sysfs sleep_state=1 → 物理 hi），然后 A 桥正转 ==="
echo 1 > $DEV/sleep_state
sleep 0.5
echo -n "  前置: "; show
python3 - <<'PY'
import os, fcntl, time
# ioctl 0x40046d18 = FWD (AIN1=0/AIN2=1? 依原厂：FWD=AIN1/0 AIN2/1 是 REV)
# 原厂：FWD: ain1=1 ain2=0 ; REV: ain1=0 ain2=1 ; STOP: 0/0
# 直接写 sysfs speed 会走驱动语义；这里用 ioctl 更贴近原厂
FD = os.open("/dev/hr8833", os.O_RDWR)
for name, cmd in (("FWD", 0x40046d18), ("REV", 0x40046d19), ("STOP", 0x40046d1a)):
    try:
        fcntl.ioctl(FD, cmd, 0)
    except OSError as e:
        print(f"  {name} ioctl 失败: {e}")
        continue
    time.sleep(1.0)
    ocp = open("/sys/class/misc/hr8833/device/ocp").read().strip()
    g = open("/sys/kernel/debug/gpio").read()
    lines = [l for l in g.splitlines() if l.strip().startswith("gpio-")]
    seg = [l for l in lines if any(k in l for k in ("ain1","ain2","sleep","ocp-det"))]
    print(f"  {name}: ocp={ocp}")
    for l in seg:
        print("     " + l.strip())
os.close(FD)
PY

echo
echo "=== [4] 对照：sysfs sleep_state=0（物理 lo=休眠），同样 A 桥正转 ==="
echo 0 > $DEV/sleep_state
sleep 0.5
python3 - <<'PY'
import os, fcntl, time
FD = os.open("/dev/hr8833", os.O_RDWR)
fcntl.ioctl(FD, 0x40046d18, 0)   # FWD
time.sleep(1.0)
ocp = open("/sys/class/misc/hr8833/device/ocp").read().strip()
g = open("/sys/kernel/debug/gpio").read()
seg = [l for l in g.splitlines() if l.strip().startswith("gpio-") and any(k in l for k in ("ain1","ain2","sleep","ocp-det"))]
print(f"  FWD(sleep_state=0): ocp={ocp}")
for l in seg:
    print("     " + l.strip())
fcntl.ioctl(FD, 0x40046d1a, 0)   # STOP
os.close(FD)
PY

echo
echo "=== 判读 ==="
echo "  若 [3] ocp=0 且 [4] ocp=1  => DTS ACTIVE_LOW 是根因，去掉即修"
echo "  若 [3][4] 都 ocp=1        => 极性不是根因，回到硬件/负载侧"
echo "  若 [3][4] 都 ocp=0        => 之前锁 OCP 的前提已变（可能 NTC/供电改善），需重测"

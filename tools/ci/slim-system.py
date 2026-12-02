#!/usr/bin/env python3
"""Slim-firmware surgery on the RK3399 MID stock system.img (raw ext4).

Operates on slim/system.img (a copy); rescue-v2/system.img stays pristine.

Changes:
  A. inject static aarch64 su  -> /xbin/su and /bin/su   (mode 0104755, uid/gid 0)
  B. replace stock bootanimation -> /media/bootanimation.zip (user-supplied Remix zip)
  C. install Dangbei launcher  -> /priv-app/DangbeiLauncher/DangbeiLauncher.apk
  D. remove third-party / test bloat + the stock desktop (fsmeeting) so that
     Dangbei becomes the only HOME handler.
"""
import os, re, subprocess, sys

ROOT = "/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup"
DEBUGFS = os.path.join(ROOT, "tools/e2fsprogs-1.47.1/b/debugfs/debugfs")
IMG = os.path.join(ROOT, "slim/system.img")
STAGING = os.path.join(ROOT, "slim/staging")

MODE_REG_644 = 33188   # 0100644
MODE_SUID_755 = 35309  # 0104755

REMOVE_APPS = [
    ("/app/FotaUpdate",        "third-party FOTA demo (com.abupdate.fota_demo_iot)"),
    ("/app/FotaUpdateReboot",  "third-party FOTA reboot agent (com.adups.fota.sysoper)"),
    ("/app/RFTestTool",        "third-party RF test tool (com.ampak.rftesttool)"),
    ("/priv-app/DeviceTest",   "vendor device test app"),
    ("/priv-app/StressTest",   "vendor stress test app (com.cghs.stresstest)"),
    ("/priv-app/RetailDemo",   "AOSP retail demo mode"),
    ("/priv-app/fsmeeting",    "STOCK DESKTOP (com.inpor.hstdone) -> replaced by Dangbei"),
]

# inode mode uid gid size date time name   (date and time are TWO whitespace-separated tokens)
LS_RE = re.compile(r"^\s*\d+\s+\d+\s+\(\d\)\s+\d+\s+\d+\s+\d+\s+\S+\s+\S+\s+(.+?)\s*$")

def dbfs(cmds, rw=True):
    args = [DEBUGFS, "-D"] + (["-w"] if rw else []) + [IMG]
    p = subprocess.run(args, input="\n".join(cmds) + "\n",
                       capture_output=True, text=True, timeout=1800)
    return p.stdout + p.stderr, p.returncode

def ls(path):
    out, _ = dbfs(["ls -l %s" % path], rw=False)
    entries = []
    for line in out.splitlines():
        if line.startswith("debugfs") or not line.strip():
            continue
        m = LS_RE.match(line)
        if not m:
            continue
        name = m.group(1)
        if name in (".", ".."):
            continue
        entries.append((name, "(2)" in line))
    return entries

def rmtree(path):
    """Recursively delete a directory tree inside the image (loop-safe)."""
    tree = []
    seen = set()
    stack = [path]
    while stack:
        d = stack.pop()
        if d in seen:
            continue
        seen.add(d)
        tree.append(d)
        for name, isdir in ls(d):
            stack.append(d.rstrip("/") + "/" + name)
    ops = []
    # files first, deepest dirs first
    for d in sorted(tree, key=len, reverse=True):
        for name, isdir in ls(d):
            full = d.rstrip("/") + "/" + name
            ops.append(("rmdir %s" % full) if isdir else ("rm %s" % full))
    for d in sorted(tree, key=len, reverse=True):
        ops.append("rmdir %s" % d)
    out, _ = dbfs(ops)
    return out, len(tree)

def step1():
    print("=" * 70); print("STEP 1  inject su + replace bootanimation + install Dangbei"); print("=" * 70, flush=True)
    ops = []
    for p in ("/xbin/su", "/bin/su"):
        ops.append("rm %s" % p)
        ops.append("write %s %s" % (os.path.join(STAGING, "su"), p))
    ops.append("rm /media/bootanimation.zip")
    ops.append("write %s /media/bootanimation.zip" % os.path.join(STAGING, "bootanimation.zip"))
    ops.append("mkdir /priv-app/DangbeiLauncher")
    ops.append("rm /priv-app/DangbeiLauncher/DangbeiLauncher.apk")
    ops.append("write %s /priv-app/DangbeiLauncher/DangbeiLauncher.apk" %
               os.path.join(STAGING, "dangbei.apk"))
    out, rc = dbfs(ops)
    print(out[-1200:], flush=True)
    fix = [
        "sif /xbin/su mode %d" % MODE_SUID_755, "sif /xbin/su uid 0", "sif /xbin/su gid 0",
        "sif /bin/su mode %d" % MODE_SUID_755, "sif /bin/su uid 0", "sif /bin/su gid 0",
        "sif /media/bootanimation.zip mode %d" % MODE_REG_644,
        "sif /media/bootanimation.zip uid 0", "sif /media/bootanimation.zip gid 0",
        "sif /priv-app/DangbeiLauncher/DangbeiLauncher.apk mode %d" % MODE_REG_644,
        "sif /priv-app/DangbeiLauncher/DangbeiLauncher.apk uid 0",
        "sif /priv-app/DangbeiLauncher/DangbeiLauncher.apk gid 0",
    ]
    out, rc = dbfs(fix)
    print(out[-800:], flush=True)
    print("debugfs rc=%d" % rc, flush=True)

def step2():
    print(); print("=" * 70); print("STEP 2  remove third-party bloat + stock desktop"); print("=" * 70, flush=True)
    for path, reason in REMOVE_APPS:
        if not ls(path):
            print("  - %-28s (absent, skip)" % path, flush=True)
            continue
        out, n = rmtree(path)
        print("  - %-28s  %-52s [%d dirs]" % (path, reason, n), flush=True)

def step3():
    print(); print("=" * 70); print("STEP 3  verify"); print("=" * 70, flush=True)
    for label, cmd in [
        ("su in /xbin",       "ls -l /xbin"),
        ("su in /bin",        "ls -l /bin"),
        ("bootanimation",     "ls -l /media"),
        ("Dangbei",           "ls -l /priv-app/DangbeiLauncher"),
        ("fsmeeting (gone?)", "ls -l /priv-app/fsmeeting"),
        ("removed bloat",     "ls -l /priv-app"),
    ]:
        out, _ = dbfs([cmd], rw=False)
        lines = [l for l in out.splitlines() if l.strip() and not l.startswith("debugfs")]
        print("\n--- %s ---" % label, flush=True)
        for l in lines[:16]:
            print("   ", l, flush=True)
        if len(lines) > 16:
            print("    ... (%d more)" % (len(lines) - 16), flush=True)

def step4():
    print(); print("=" * 70); print("STEP 4  ext4 integrity check (e2fsck -fn)"); print("=" * 70, flush=True)
    e2fsck = os.path.join(ROOT, "tools/e2fsprogs-1.47.1/b/e2fsck/e2fsck")
    if not os.path.exists(e2fsck):
        print("e2fsck missing; skipping", flush=True); return
    p = subprocess.run([e2fsck, "-fn", IMG], capture_output=True, text=True, timeout=3600)
    print(p.stdout[-2500:], flush=True)
    if p.stderr.strip():
        print("STDERR:", p.stderr[-800:], flush=True)
    print("e2fsck rc=%d  (0 = clean, 1 = errors corrected [we used -n so none], 2 = reboot needed, 4 = errors left)" % p.returncode, flush=True)

def main():
    if not os.path.exists(DEBUGFS):
        print("debugfs missing:", DEBUGFS); return 2
    step1(); step2(); step3(); step4()
    print("\nSURGERY_ALL_DONE", flush=True)
    return 0

if __name__ == "__main__":
    sys.exit(main())

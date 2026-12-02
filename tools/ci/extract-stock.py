#!/usr/bin/env python3
"""从全盘镜像按正确 LBA 提取分区（修复 rescue/*.img 的 +8192 扇区错位问题）

用法: python3 tools/ci/extract-stock.py
输出: stock/<name>.img
"""
import os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
FULL = os.path.join(ROOT, "rescue", "rk3399-mid-emmc-full-20261110.img")
OUT  = os.path.join(ROOT, "stock")

# name, start_lba, sectors
PARTS = [
    ("uboot",        8192,    8192),
    ("trust",        16384,   8192),
    ("misc",         24576,   8192),
    ("resource",     32768,   32768),
    ("kernel",       65536,   49152),
    ("boot",         114688,  65536),
    ("recovery",     180224,  131072),
    ("backup",       311296,  229376),
    ("cache",        540672,  262144),
    ("system",       802816,  3145728),
    ("metadata",     3948544, 32768),
    ("verity_mode",  3981312, 64),
    ("baseparamer",  3981376, 8192),
    ("frp",          3989568, 1024),
]

MAGIC = {
    "uboot": b"LOADER", "trust": b"BL3X", "resource": b"RSCE",
    "kernel": b"KRNL", "boot": b"ANDROID!", "recovery": b"ANDROID!",
}

def main():
    if not os.path.exists(FULL):
        sys.exit("FATAL: 全盘镜像不存在")
    os.makedirs(OUT, exist_ok=True)
    total = 0
    with open(FULL, "rb") as src:
        for name, lba, secs in PARTS:
            off = lba * 512
            size = secs * 512
            dst_path = os.path.join(OUT, name + ".img")
            src.seek(off)
            with open(dst_path, "wb") as dst:
                left = size
                while left > 0:
                    buf = src.read(min(left, 16 << 20))
                    if not buf:
                        break
                    dst.write(buf)
                    left -= len(buf)
            got = os.path.getsize(dst_path)
            # 校验 magic
            with open(dst_path, "rb") as f:
                head = f.read(16)
            chk = ""
            if name in MAGIC:
                ok = head.startswith(MAGIC[name])
                chk = ("OK " if ok else "BAD") + " magic=" + repr(head[:8])
            elif name == "misc":
                chk = "OK  (全零)" if head.strip(b"\0") == b"" else "BAD 非零"
            elif name in ("system", "cache", "metadata"):
                with open(dst_path, "rb") as f:
                    f.seek(0x438); sb = f.read(2)
                chk = ("OK " if sb == b"\x53\xef" else "BAD") + " ext4=" + sb.hex()
            print(f"  {name:<13} LBA {lba:<8} {got:>12,} B  {chk}")
            total += got
    print(f"\n总计 {total:,} B ({total/1024/1024/1024:.2f} GiB) -> {OUT}")

if __name__ == "__main__":
    main()

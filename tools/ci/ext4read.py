#!/usr/bin/env python3
"""Pure-Python ext4 (raw image) reader for the RK3399 MID stock system.img.

No external deps. Purpose: enumerate /system/app + /system/priv-app APKs, extract each
APK's package name (via a minimal AXML parser), identify the stock launcher and
third-party bloat, and report free space -- all without needing debugfs/e2fsprogs.

Supported: ext2/3/4 superblock, group descriptors, extents (no ext4 dir_index
hashed trees beyond linear fallback), file data reads.
"""
import struct, sys, os, zipfile, io

SB_OFF = 1024

class Ext4:
    def __init__(self, path):
        self.f = open(path, "rb")
        sb = self._read_at(SB_OFF, 1024)
        self.sb = sb
        self.inodes_count = struct.unpack_from("<I", sb, 0)[0]
        self.blocks_count_lo = struct.unpack_from("<I", sb, 4)[0]
        self.first_data_block = struct.unpack_from("<I", sb, 20)[0]
        self.log_block_size = struct.unpack_from("<I", sb, 24)[0]
        self.block_size = 1024 << self.log_block_size
        self.blocks_per_group = struct.unpack_from("<I", sb, 32)[0]
        self.inodes_per_group = struct.unpack_from("<I", sb, 40)[0]
        self.magic = struct.unpack_from("<H", sb, 56)[0]
        self.free_blocks_lo = struct.unpack_from("<I", sb, 12)[0]
        self.free_inodes = struct.unpack_from("<I", sb, 16)[0]
        self.feature_incompat = struct.unpack_from("<I", sb, 96)[0]
        self.desc_size = struct.unpack_from("<H", sb, 254)[0] if self.feature_incompat & 0x80 else 32
        self.groups = (self.blocks_count_lo - self.first_data_block + self.blocks_per_group - 1)//self.blocks_per_group
        self._gd = self._read_group_desc()

    def _read_at(self, off, n):
        self.f.seek(off)
        return self.f.read(n)

    def _read_group_desc(self):
        gd_block = self.first_data_block + 1
        raw = self._read_at(gd_block * self.block_size, self.groups * self.desc_size)
        gds = []
        for i in range(self.groups):
            base = i * self.desc_size
            bg_inode_table_lo = struct.unpack_from("<I", raw, base + 8)[0]
            bg_free_blocks_lo = struct.unpack_from("<H", raw, base + 12)[0]
            bg_free_inodes_lo = struct.unpack_from("<H", raw, base + 14)[0]
            gds.append((bg_inode_table_lo, bg_free_blocks_lo, bg_free_inodes_lo))
        return gds

    def inode(self, ino):
        if ino < 1 or ino > self.inodes_count:
            return None
        g = (ino - 1) // self.inodes_per_group
        idx = (ino - 1) % self.inodes_per_group
        itable = self._gd[g][0]
        raw = self._read_at((itable * self.block_size) + idx * 256, 256)
        if len(raw) < 256:
            return None
        mode = struct.unpack_from("<H", raw, 0)[0]
        size_lo = struct.unpack_from("<I", raw, 4)[0]
        flags = struct.unpack_from("<I", raw, 32)[0]
        size_hi = struct.unpack_from("<I", raw, 108)[0]
        size = size_lo | (size_hi << 32) if (flags & 0x1000) else size_lo
        i_block = raw[40:100]
        uid = struct.unpack_from("<H", raw, 2)[0]
        gid = struct.unpack_from("<H", raw, 24)[0]
        return dict(ino=ino, mode=mode, size=size, flags=flags, i_block=i_block, uid=uid, gid=gid)

    def block_list(self, ino, max_blocks=200000):
        """Return list of logical blocks (file data) for an inode (extents or classic)."""
        inode = self.inode(ino)
        if not inode:
            return []
        ib = inode["i_block"]
        out = []
        magic, entries, maxe, depth = struct.unpack_from("<HHHH", ib, 0)
        if magic == 0xF30A:  # ext4_extent_header
            if depth == 0:
                for i in range(entries):
                    off = 12 + i*12
                    ee_block, ee_len, ee_start_hi, ee_start_lo = struct.unpack_from("<IHHI", ib, off)
                    if ee_len > 32768:  # uninitialized extent
                        ee_len -= 32768
                        continue
                    phys = (ee_start_hi << 32) | ee_start_lo
                    for k in range(ee_len):
                        out.append(phys + k)
            else:
                for i in range(entries):
                    off = 12 + i*12
                    ei_block, ei_len, ei_leaf_hi, ei_leaf_lo = struct.unpack_from("<IHHI", ib, off)
                    leaf = self._read_at(((ei_leaf_hi << 32) | ei_leaf_lo) * self.block_size, self.block_size)
                    lmagic, lentries, lmax, ldepth = struct.unpack_from("<HHHH", leaf, 0)
                    for j in range(lentries):
                        loff = 12 + j*12
                        l_block, l_len, l_start_hi, l_start_lo = struct.unpack_from("<IHHI", leaf, loff)
                        if l_len > 32768:
                            l_len -= 32768
                            continue
                        phys = (l_start_hi << 32) | l_start_lo
                        for k in range(l_len):
                            out.append(phys + k)
        else:
            # classic indirect blocks
            n = struct.unpack_from("<15I", ib, 0)
            ptrs = list(n[:12])
            for b in n[12:13]:
                ptrs += list(struct.unpack("<%dI" % (self.block_size//4), self._read_at(b*self.block_size, self.block_size))) if b else []
            for b in ptrs:
                if b:
                    out.append(b)
        return out[:max_blocks]

    def read_inode(self, ino, size=None):
        inode = self.inode(ino)
        if not inode:
            return b""
        blks = self.block_list(ino)
        if not blks:
            return b""
        data = b"".join(self._read_at(b*self.block_size, self.block_size) for b in blks)
        if size is None:
            size = inode["size"]
        return data[:size]

    def listdir(self, ino):
        """Return list of (name, inode, file_type) in a directory inode."""
        data = self.read_inode(ino)
        entries = []
        pos = 0
        while pos + 8 <= len(data):
            child_ino, rec_len = struct.unpack_from("<IH", data, pos)
            name_len = data[pos+6]
            ftype = data[pos+7]
            if rec_len < 8 or pos + rec_len > len(data):
                break
            if child_ino != 0 and name_len > 0:
                name = data[pos+8: pos+8+name_len].decode("utf-8", errors="replace")
                entries.append((name, child_ino, ftype))
            pos += rec_len
        return entries

    def resolve(self, path):
        """Resolve '/system/app' -> inode number."""
        ino = 2  # root
        for part in [p for p in path.split("/") if p]:
            found = None
            for name, child, ftype in self.listdir(ino):
                if name == part:
                    found = child
                    break
            if found is None:
                return None
            ino = found
        return ino

    def walk(self, path, max_depth=3, depth=0):
        """Walk a directory tree yielding (fullpath, inode, is_dir)."""
        ino = self.resolve(path)
        if ino is None:
            return
        for name, child, ftype in self.listdir(ino):
            p = path.rstrip("/") + "/" + name
            isdir = (ftype == 2)
            yield p, child, isdir
            if isdir and depth < max_depth:
                yield from self.walk(p, max_depth, depth+1)

# ---------- minimal AXML parser (for package names) ----------
def parse_axml_strings(data):
    out = []
    def walk(start, end):
        pos = start
        while pos + 8 <= end and pos + 8 <= len(data):
            ctype, csize = struct.unpack_from("<II", data, pos)
            if csize < 8: break
            if ctype == 0x001C0001:
                out.extend(_pool(data, pos))
            if ctype in (0x00080003, 0x00100100, 0x00100102, 0x00100101):
                walk(pos+8, min(pos+csize, end))
            pos += csize
    walk(0, len(data))
    return out

def _pool(buf, off):
    sp_count, = struct.unpack_from("<I", buf, off+8)
    flags, = struct.unpack_from("<I", buf, off+16)
    utf8 = (flags & 0x100) != 0
    offsets = struct.unpack_from("<%dI" % sp_count, buf, off+28) if sp_count else ()
    data_start = off + 28 + sp_count*4
    strings = []
    for o in offsets:
        p = data_start + o
        try:
            if utf8:
                def uleb(p):
                    r = 0; s = 0
                    while True:
                        b = buf[p]; p += 1
                        r |= (b & 0x7F) << s
                        if not (b & 0x80): break
                        s += 7
                    return r, p
                n, p = uleb(p); _, p = uleb(p)
                strings.append(buf[p:p+n].decode("utf-8", errors="replace"))
            else:
                n, = struct.unpack_from("<H", buf, p)
                strings.append(buf[p+2:p+2+n*2].decode("utf-16-le", errors="replace"))
        except Exception:
            strings.append("")
    return strings

def apk_package(apk_bytes):
    try:
        z = zipfile.ZipFile(io.BytesIO(apk_bytes))
        data = z.read("AndroidManifest.xml")
    except Exception as e:
        return None, [], str(e)
    strings = parse_axml_strings(data)
    pkgs = [s for s in strings if s.startswith("com.") and s.count(".") >= 2 and "(" not in s]
    has_home = "android.intent.category.HOME" in strings
    has_launcher = "android.intent.category.LAUNCHER" in strings
    return (pkgs[0] if pkgs else None), strings, (has_home, has_launcher)

def main():
    img = sys.argv[1]
    mode = sys.argv[2] if len(sys.argv) > 2 else "info"
    fs = Ext4(img)
    if mode == "info":
        bs = fs.block_size
        print("block_size=%d blocks=%d groups=%d" % (bs, fs.blocks_count_lo, fs.groups))
        print("free_blocks=%d => free bytes ~ %.2f MB" % (fs.free_blocks_lo, fs.free_blocks_lo*bs/1048576))
        print("inodes=%d free_inodes=%d" % (fs.inodes_count, fs.free_inodes))
        for i, g in enumerate(fs._gd[:8]):
            print("  group%d inode_table=block %d free_blocks=%d free_inodes=%d" % (i, g[0], g[1], g[2]))
    elif mode == "apps":
        targets = ["/app", "/priv-app", "/vendor/app"]
        for t in targets:
            ino = fs.resolve(t)
            print("\n### %s  (inode=%s)" % (t, ino))
            if ino is None:
                print("  (not present)")
                continue
            for name, child, ftype in fs.listdir(ino):
                if ftype != 2:
                    continue
                pin = fs.resolve(t + "/" + name)
                apks = []
                if pin:
                    for n2, c2, t2 in fs.listdir(pin):
                        if n2.endswith(".apk"):
                            apks.append((n2, c2))
                print("  %-40s apk=%s" % (name, ",".join(a[0] for a in apks) if apks else "(none)"))
                for an, ci in apks:
                    try:
                        data = fs.read_inode(ci)
                        pkg, strings, cats = apk_package(data)
                    except Exception as e:
                        pkg, cats = None, ("err", str(e))
                    print("       %-45s pkg=%s HOME=%s LAUNCHER=%s size=%d" % (
                        an, pkg, cats[0], cats[1], len(data) if 'data' in dir() else 0))
    elif mode == "find":
        # find a path and print its inode + mode
        p = sys.argv[3]
        ino = fs.resolve(p)
        print(p, "->", ino)
        if ino:
            i = fs.inode(ino)
            print("  mode=0o%o size=%d uid=%d gid=%d" % (i["mode"], i["size"], i["uid"], i["gid"]))

if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Minimal Android binary XML (AXML) parser to check whether an APK declares
android.intent.category.HOME and android.intent.action.MAIN / LAUNCHER,
and to extract the package name. Avoids needing aapt/Android SDK."""
import sys, struct, zlib

def parse_strings(buf, pool_off, pool_size):
    # string pool chunk
    # chunk type 0x001C0001
    hdr = buf[pool_off:pool_off+8]
    ctype, csize = struct.unpack("<II", hdr)
    # header is 8 + 20 bytes for resstringpool_header? Actually ResChunk_header(8) + ResStringPool_header(20)
    # parse ResStringPool_header
    h = buf[pool_off+8:pool_off+8+20]
    sp_count, sp_styleoff = struct.unpack("<II", h[0:8])
    sp_flags = struct.unpack("<I", h[8:12])[0]
    # sp_flags bit0 = isUTF8
    utf8 = (sp_flags & 0x100) != 0  # actually flag UTF8 = 0x100? spec: FLAG_UTF8 = 1<<8
    # offsets follow at pool_off+28
    offsets = []
    base = pool_off + 28
    for i in range(sp_count):
        offsets.append(struct.unpack("<I", buf[base + i*4: base + i*4 + 4])[0])
    strings = []
    data_start = base + sp_count*4
    if not utf8:
        for off in offsets:
            p = data_start + off
            (sz,) = struct.unpack("<H", buf[p:p+2])
            # 2-byte length then UTF-16
            s = buf[p+2:p+2+sz*2].decode("utf-16-le", errors="replace")
            strings.append(s)
    else:
        for off in offsets:
            p = data_start + off
            # uleb128 length
            def read_uleb(p):
                result = 0; shift = 0
                while True:
                    b = buf[p]; p += 1
                    result |= (b & 0x7F) << shift
                    if (b & 0x80) == 0: break
                    shift += 7
                return result, p
            sz, p = read_uleb(p)
            # char count then data
            _, p = read_uleb(p)
            s = buf[p:p+sz].decode("utf-8", errors="replace")
            strings.append(s)
    return strings

def find_manifest_apk(path):
    # open zip, read AndroidManifest.xml
    import zipfile
    z = zipfile.ZipFile(path)
    data = z.read("AndroidManifest.xml")
    return data

def walk_chunks(data, start, end, strings):
    pos = start
    while pos + 8 <= end and pos + 8 <= len(data):
        ctype, csize = struct.unpack("<II", data[pos:pos+8])
        if csize < 8:
            break
        if ctype == 0x001C0001:  # RES_STRING_POOL
            strings.extend(parse_strings(data, pos, csize))
        # descend into container chunks (AXML_FILE = 0x00080003, XML hierarchy = 0x00100100 etc.)
        if ctype in (0x00080003, 0x00100100, 0x00100102, 0x00100101):
            walk_chunks(data, pos + 8, min(pos + csize, end), strings)
        pos += csize
    return strings

def parse_axml(data):
    # AXML starts with 0x00080003 (AXML_FILE) whose body contains StringPool + content
    strings = []
    walk_chunks(data, 0, len(data), strings)
    return strings

def main():
    apk = sys.argv[1]
    data = find_manifest_apk(apk)
    strings = parse_axml(data)
    print("=== decoded string pool (%d strings) ===" % len(strings))
    toks = ("HOME", "LAUNCHER", "MAIN", "package", "dangbei", "com.")
    for s in strings:
        if any(t.lower() in s.lower() for t in toks):
            print("  ", repr(s))
    # presence checks
    joined = "\n".join(strings)
    print("\n=== category/action checks ===")
    for key in ("android.intent.category.HOME", "android.intent.category.LAUNCHER",
                "android.intent.action.MAIN", "android.intent.action.LAUNCHER"):
        print("  %-45s %s" % (key, "YES" if key in joined else "no"))
    # package name heuristic
    pkgs = [s for s in strings if s.startswith("com.") and s.count(".") >= 2]
    print("\n=== likely package names ===")
    for p in sorted(set(pkgs))[:20]:
        print("  ", p)

if __name__ == "__main__":
    main()

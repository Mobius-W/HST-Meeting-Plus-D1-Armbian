#!/usr/bin/env python3
"""Build the 550W boot logo into slim/resource.img (exact 2074676-byte 8bpp BMP slots).

Source: /Users/wcg/Downloads/Android/Remix mini/bootlogo.bmp  (1280x720, 24bpp)
Target : 1920x1080 (exact 1.5x scale, same 16:9 -> no crop, no distortion)
Output : 8bpp BMP, 255-entry palette, EXACTLY 2074676 bytes (byte-identical layout
         to the stock logo slots) so the RSCE container needs zero changes.

Palette strategy: if the source is pure grayscale (r==g==b) we use a 256-step
grayscale ramp, which preserves anti-aliased edges exactly. Otherwise we fall
back to a 6x6x6 uniform cube (216 colors).
"""
import struct, os, sys
import numpy as np

SRC = "/Users/wcg/Downloads/Android/Remix mini/bootlogo.bmp"
ROOT = "/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup"
RES = os.path.join(ROOT, "slim/resource.img")
SLOTS = {"logo.bmp": 0x13A00, "logo_kernel.bmp": 0x20E400}
TARGET = 2074676
W, H = 1920, 1080
OUT_PNG = os.path.join(ROOT, "slim/bootlogo_preview.png")

def read_bmp24(path):
    d = open(path, "rb").read()
    assert d[:2] == b"BM", "not BMP"
    offbits = struct.unpack("<I", d[10:14])[0]
    w, h = struct.unpack("<ii", d[18:26])
    bpp = struct.unpack("<H", d[28:30])[0]
    comp = struct.unpack("<I", d[30:34])[0]
    assert bpp == 24 and comp == 0, (bpp, comp)
    stride = (w*3 + 3) & ~3
    buf = bytearray(w*h*3)
    for y in range(h):
        s = offbits + y*stride
        dst = (h-1-y)*w*3 if h > 0 else y*w*3
        buf[dst:dst+w*3] = d[s:s+w*3]
    a = np.frombuffer(bytes(buf), dtype=np.uint8).reshape(h, w, 3).astype(np.float32)
    return a

def bilinear_resize(a, W2, H2):
    H1, w1, _ = a.shape
    sy = (np.arange(H2, dtype=np.float32) + 0.5) * (H1 / H2) - 0.5
    sx = (np.arange(W2, dtype=np.float32) + 0.5) * (w1 / W2) - 0.5
    sy = np.clip(sy, 0, H1-1); sx = np.clip(sx, 0, w1-1)
    y0 = np.floor(sy).astype(np.int32); x0 = np.floor(sx).astype(np.int32)
    y1 = np.minimum(y0+1, H1-1);     x1 = np.minimum(x0+1, w1-1)
    wy = (sy - y0)[:, None, None];   wx = (sx - x0)[None, :, None]
    p00 = a[np.ix_(y0, x0)]; p01 = a[np.ix_(y0, x1)]
    p10 = a[np.ix_(y1, x0)]; p11 = a[np.ix_(y1, x1)]
    top = p00*(1-wx) + p01*wx
    bot = p10*(1-wx) + p11*wx
    return top*(1-wy) + bot*wy

def build_palette_and_indices(rgb):
    """rgb: HxWx3 float 0..255 -> (indices uint8 HxW, palette list of 255 (r,g,b))"""
    r, g, b = rgb[:, :, 0], rgb[:, :, 1], rgb[:, :, 2]
    is_gray = np.all(np.abs(r-g) < 2) and np.all(np.abs(g-b) < 2)
    if is_gray:
        idx = np.clip(np.round(r), 0, 255).astype(np.uint8)
        pal = [(i, i, i) for i in range(255)]
        return idx, pal, "grayscale-256 ramp"
    # 6x6x6 uniform cube
    idxmap = {}
    pal = []
    for rr in range(6):
        for gg in range(6):
            for bb in range(6):
                cr = min(255, rr*51); cg = min(255, gg*51); cb = min(255, bb*51)
                idxmap[(cr, cg, cb)] = len(pal); pal.append((cr, cg, cb))
    rq = np.minimum(255, (r // 51) * 51)
    gq = np.minimum(255, (g // 51) * 51)
    bq = np.minimum(255, (b // 51) * 51)
    lut = np.zeros((256, 256, 256), dtype=np.uint8)
    for (cr, cg, cb), v in idxmap.items():
        lut[cr, cg, cb] = v
    idx = lut[rq.astype(int), gq.astype(int), bq.astype(int)].astype(np.uint8)
    pal = pal + [(0, 0, 0)] * (255 - len(pal))
    return idx, pal, "6x6x6 uniform cube"

def make_bmp8(idx, pal):
    # BITMAPFILEHEADER
    bfSize = TARGET
    bfOffBits = 54 + 255*4
    hdr = b'BM' + struct.pack("<I", bfSize) + b'\x00\x00' + b'\x00\x00' + struct.pack("<I", bfOffBits)
    # BITMAPINFOHEADER (40 bytes)
    info = struct.pack("<I", 40) + struct.pack("<i", W) + struct.pack("<i", H)
    info += struct.pack("<H", 1) + struct.pack("<H", 8)
    info += struct.pack("<I", 0) + struct.pack("<I", W*H)
    info += struct.pack("<i", 2835) + struct.pack("<i", 2835)
    info += struct.pack("<I", 255) + struct.pack("<I", 255)
    # palette: BMP stores B,G,R,0
    palbytes = b''.join(struct.pack("BBBB", bb, gg, rr, 0) for (rr, gg, bb) in pal)
    assert len(palbytes) == 1020
    # pixels stored bottom-up (biHeight positive)
    pixels = np.flipud(idx).tobytes()
    assert len(pixels) == W*H
    body = hdr + info + palbytes + pixels
    if len(body) < TARGET:
        body += b'\x00' * (TARGET - len(body))
    assert len(body) == TARGET, (len(body), TARGET)
    return body

def write_png(path, rgb):
    """minimal PNG writer for visual verification"""
    import zlib
    h, w, _ = rgb.shape
    raw = b"".join(b"\x00" + rgb[y].astype(np.uint8).tobytes() for y in range(h))
    def chunk(t, d):
        c = struct.pack(">I", len(d)) + t + d
        return c + struct.pack(">I", zlib.crc32(t+d) & 0xffffffff)
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 6))
    png += chunk(b"IEND", b"")
    open(path, "wb").write(png)

def main():
    a = read_bmp24(SRC)
    print("source: %dx%d" % (a.shape[1], a.shape[0]))
    big = bilinear_resize(a, W, H)
    idx, pal, mode = build_palette_and_indices(big)
    print("quantization:", mode)
    print("index range: %d..%d" % (idx.min(), idx.max()))
    bmp = make_bmp8(idx, pal)

    base = open(os.path.join(ROOT, "rescue-v2/resource.img"), "rb").read()
    out = bytearray(base)
    for name, off in SLOTS.items():
        out[off:off+TARGET] = bmp
    open(RES, "wb").write(bytes(out))

    d = bytes(out)
    ok = True
    for name, off in SLOTS.items():
        sig = d[off:off+2]
        fsize = struct.unpack("<I", d[off+2:off+6])[0]
        w, h = struct.unpack("<ii", d[off+18:off+26])
        bpp = struct.unpack("<H", d[off+28:off+30])[0]
        offb = struct.unpack("<I", d[off+10:off+14])[0]
        good = (sig == b'BM' and fsize == TARGET and w == W and h == H and bpp == 8 and offb == 1074)
        ok = ok and good
        print("verify %-16s %s fsize=%d %dx%d bpp=%d offbits=%d" %
              (name, "OK" if good else "FAIL", fsize, w, h, bpp, offb))
    # entry size fields unchanged
    for be in (0x200, 0x400, 0x600):
        en = d[be+4:be+4+32].split(b'\x00')[0].decode('latin1')
        sz = struct.unpack("<I", d[be+0x108:be+0x10C])[0]
        if en in SLOTS:
            assert sz == TARGET, (en, sz)
            print("entry %-16s size=%d unchanged OK" % (en, sz))
    # visual preview
    palarr = np.array(pal + [(0,0,0)], dtype=np.uint8)
    rgb = palarr[idx]
    write_png(OUT_PNG, rgb)
    print("preview:", OUT_PNG)
    if not ok:
        sys.exit(1)

if __name__ == "__main__":
    main()

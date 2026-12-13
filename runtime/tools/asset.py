"""gsd-hyb asset tool, called by gsd-hyb.ps1 and gsd-hyb.sh (same program, so both give the same bytes).

  asset.py convert <from> <to> [WxH] [cover|contain] [png|jpg|webp]
      Copy an image to the project: crop or pad to the size, convert the format (default: from the
      extension of <to>). Needs Pillow.
  asset.py check <ASSETS.md> <project root>
      For every row of the tables in ASSETS.md with a Path and a Size or Format column, check that
      the file exists and has that size and format. Rows whose Status is "planned" are skipped.
      Standard library only. Prints one line per problem and "#assets <checked> <problems>".
"""
import os
import re
import struct
import sys

FORMATS = {"png": "PNG", "jpg": "JPEG", "jpeg": "JPEG", "webp": "WEBP", "gif": "GIF"}


def fail(msg):
    print("ERROR: " + msg)
    sys.exit(1)


def convert(src, dst, size="", fit="cover", fmt=""):
    size = "" if size == "-" else size
    fmt = "" if fmt == "-" else fmt
    try:
        from PIL import Image, ImageOps
    except ImportError:
        fail("asset needs Python with Pillow: pip install pillow")
    if not os.path.isfile(src):
        fail("source image not found: " + src)
    ext = os.path.splitext(dst)[1].lower().lstrip(".")
    fmt = (fmt or ext).lower()
    if fmt not in FORMATS:
        fail("unknown format '%s' (png, jpg, webp or gif)" % fmt)
    if ext and FORMATS.get(ext) != FORMATS[fmt]:
        fail("the extension of %s does not match the format %s" % (dst, fmt))
    with Image.open(src) as im:
        im.load()
        src_size = "%dx%d" % im.size
        if size:
            m = re.fullmatch(r"(\d+)x(\d+)", size)
            if not m or int(m.group(1)) < 1 or int(m.group(2)) < 1:
                fail("--size must be WIDTHxHEIGHT, e.g. 512x512 (got '%s')" % size)
            wh = (int(m.group(1)), int(m.group(2)))
            if fit == "contain":
                im = ImageOps.pad(im.convert("RGBA"), wh, method=Image.LANCZOS, color=(0, 0, 0, 0))
            elif fit == "cover":
                im = ImageOps.fit(im, wh, method=Image.LANCZOS)
            else:
                fail("--fit must be cover or contain (got '%s')" % fit)
        if FORMATS[fmt] == "JPEG" and im.mode not in ("RGB", "L"):
            im = im.convert("RGB")
        d = os.path.dirname(dst)
        if d:
            os.makedirs(d, exist_ok=True)
        im.save(dst, FORMATS[fmt])
        print("asset: %s (%s) -> %s (%dx%d, %s)" % (src.replace("\\", "/"), src_size, dst.replace("\\", "/"), im.size[0], im.size[1], fmt))


def image_info(path):
    """(format, width, height) from the file header, standard library only; None when unknown."""
    with open(path, "rb") as f:
        h = f.read(32)
        if h[:8] == b"\x89PNG\r\n\x1a\n":
            w, hh = struct.unpack(">II", h[16:24]); return "png", w, hh
        if h[:6] in (b"GIF87a", b"GIF89a"):
            w, hh = struct.unpack("<HH", h[6:10]); return "gif", w, hh
        if h[:4] == b"RIFF" and h[8:12] == b"WEBP":
            kind = h[12:16]
            if kind == b"VP8X":
                w = 1 + int.from_bytes(h[24:27], "little"); hh = 1 + int.from_bytes(h[27:30], "little"); return "webp", w, hh
            f.seek(0); b = f.read(40)
            if kind == b"VP8 ":
                w, hh = struct.unpack("<HH", b[26:30]); return "webp", w & 0x3FFF, hh & 0x3FFF
            if kind == b"VP8L":
                v = int.from_bytes(b[21:25], "little"); return "webp", (v & 0x3FFF) + 1, ((v >> 14) & 0x3FFF) + 1
            return "webp", 0, 0
        if h[:2] == b"\xff\xd8":
            f.seek(2)
            while True:
                m = f.read(2)
                if len(m) < 2 or m[0] != 0xFF:
                    return "jpg", 0, 0
                while m[1] == 0xFF:
                    m = m[:1] + f.read(1)
                ln = struct.unpack(">H", f.read(2))[0]
                if m[1] in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF):
                    hh, w = struct.unpack(">xHH", f.read(5)); return "jpg", w, hh
                f.seek(ln - 2, 1)
        if h.lstrip()[:4] in (b"<svg", b"<?xm"):
            return "svg", 0, 0
    return None


def cells(line):
    s = line.strip()
    if not s.startswith("|"):
        return None
    return [c.strip().strip("`").strip() for c in s.strip("|").split("|")]


def check(assets_md, root):
    problems, checked = [], 0
    cols = None
    with open(assets_md, encoding="utf-8-sig") as f:
        lines = f.read().splitlines()
    for n, line in enumerate(lines, 1):
        c = cells(line)
        if c is None:
            cols = None
            continue
        if cols is None:
            low = [x.lower() for x in c]
            if "path" in low and ("size" in low or "format" in low):
                cols = {k: low.index(k) for k in ("path", "size", "format", "status") if k in low}
            continue
        if all(re.fullmatch(r":?-+:?", x) for x in c if x):
            continue
        get = lambda k: c[cols[k]] if k in cols and cols[k] < len(c) else ""
        path = get("path")
        if not path or get("status").lower() == "planned":
            continue
        checked += 1
        where = "ASSETS.md:%d %s" % (n, path)
        full = os.path.join(root, path)
        if not os.path.isfile(full):
            problems.append(where + ": file missing")
            continue
        info = image_info(full)
        fmt = get("format").lower().lstrip(".")
        if fmt:
            want = "jpg" if fmt == "jpeg" else fmt
            got = info[0] if info else "unknown"
            if got != want:
                problems.append("%s: format is %s, expected %s" % (where, got, want))
        size = get("size").replace(" ", "").lower().replace("×", "x")
        if size and re.fullmatch(r"\d+x\d+", size):
            if info and info[1] and "%dx%d" % (info[1], info[2]) != size:
                problems.append("%s: size is %dx%d, expected %s" % (where, info[1], info[2], size))
            elif not info or not info[1]:
                problems.append("%s: size unreadable, expected %s" % (where, size))
    for p in problems:
        print(p)
    print("#assets %d %d" % (checked, len(problems)))


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["convert"] and 3 <= len(a) <= 6:
        convert(*a[1:])
    elif a[:1] == ["check"] and len(a) == 3:
        check(a[1], a[2])
    else:
        print(__doc__)
        sys.exit(2)

#!/opt/homebrew/bin/python3
"""gen-icon.py: draw the NeXTerm application icon and write it as an OPENSTEP TIFF.

Usage: tools/gen-icon.py [-bits 4|8] [-o OUT.tiff] [-png OUT.png]
  -bits N       bits per sample of the colour image (default 4, the stock form)
  -o OUT        the TIFF file (default: app/NeXTerm.tiff of this repo)
  -png OUT      also write the colour image as stored (straight alpha) as a PNG, for the Mac renders

Needs PIL: use Homebrew python3 (/opt/homebrew/bin/python3). /usr/bin/python3 has no PIL.

The TIFF has the form of the stock OPENSTEP 4.2 application icon: big-endian, no compression,
two 48x48 images, each with an associated (premultiplied) alpha sample:
  1. 2 bits per sample grey (min-is-black), planar (one strip for grey, one for alpha);
  2. RGB, one plane, at -bits bits per sample (the stock icon uses 4).
The window server picks the image that fits the display depth. An 8-bit image shows exactly in
the app tile, but the File Viewer dithers it to 4 bits per sample (M5.3 probe, 2026-12-07).
So the default is 4: then the File Viewer and the tile show the same pixels.

PIL cannot write either image, so this script writes the TIFF bytes itself.
"""
import os
import struct
import sys

from PIL import Image, ImageDraw, ImageFilter

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
W = H = 48


# ---------------------------------------------------------------- drawing helpers

def rect(d, x0, y0, x1, y1, fill):
    """Fill the pixels x0..x1, y0..y1 (both ends included)."""
    d.rectangle([x0, y0, x1, y1], fill=fill)


def soft_shadow(img, box, dx, dy, blur, alpha):
    """Composite a soft shadow of the rectangle box under img, moved by dx, dy (light from the top left)."""
    sh = Image.new("L", img.size, 0)
    ImageDraw.Draw(sh).rectangle([box[0] + dx, box[1] + dy, box[2] + dx, box[3] + dy], fill=alpha)
    sh = sh.filter(ImageFilter.GaussianBlur(blur))
    base = Image.new("RGBA", img.size, (0, 0, 0, 0))
    base.putalpha(sh)
    return Image.alpha_composite(base, img)


# ---------------------------------------------------------------- the icon

# A terminal window, upright and flat-on (so it does not read as a monitor), with a big '>' prompt
# and an amber '_' cursor. 4.2 icon style: light from the top left, 1 px bevels, a soft shadow at
# the bottom right. Every area maps to one of the four greys of the 2-bit image; the cursor maps
# to light grey, not black. Glyphs are drawn pixel by pixel, without antialiasing.
BLACK = (0, 0, 0, 255)
WHITE = (255, 255, 255, 255)
LIGHT = (0xAA, 0xAA, 0xAA, 255)   # window frame, the grey of an OPENSTEP window
DARK = (0x55, 0x55, 0x55, 255)    # lower bevel edge
SCREEN = (0x1C, 0x24, 0x30, 255)  # blue-black
AMBER = (0xE0, 0xA0, 0x20, 255)
SHADOW_ALPHA = 102                # 40 % black


def glyph(d, x, y, rows, fill):
    """rows: strings, '#' = a pixel on."""
    for j, row in enumerate(rows):
        for i, c in enumerate(row):
            if c == "#":
                d.point((x + i, y + j), fill=fill)


def chevron(height, stroke):
    """A '>' of the given odd height at 45 degrees; each row is `stroke` pixels wide."""
    half = height // 2
    w = half + stroke
    return ["".join("#" if half - abs(j - half) <= i < half - abs(j - half) + stroke else "."
                    for i in range(w)) for j in range(height)]


def close_box(d, x, y):
    """A plain 5x5 raised button at the right of the title bar (an X does not fit in 3x3 pixels)."""
    rect(d, x, y, x + 4, y + 4, LIGHT)
    rect(d, x, y, x + 4, y, WHITE)
    rect(d, x, y, x, y + 4, WHITE)
    rect(d, x + 1, y + 4, x + 4, y + 4, DARK)
    rect(d, x + 4, y + 1, x + 4, y + 4, DARK)


def window(d, x0, y0, x1, y1, title_h):
    """Black outline, raised bevel, black title bar with a close box, screen sunken and inset 2 px.
    Returns the screen's fill rectangle (inside its bevel)."""
    rect(d, x0, y0, x1, y1, BLACK)
    rect(d, x0 + 1, y0 + 1, x1 - 1, y1 - 1, LIGHT)
    rect(d, x0 + 1, y0 + 1, x1 - 1, y0 + 1, WHITE)
    rect(d, x0 + 1, y0 + 1, x0 + 1, y1 - 1, WHITE)
    rect(d, x0 + 2, y1 - 1, x1 - 1, y1 - 1, DARK)
    rect(d, x1 - 1, y0 + 2, x1 - 1, y1 - 1, DARK)
    ix0, iy0, ix1, iy1 = x0 + 2, y0 + 2, x1 - 2, y1 - 2      # inside the bevel
    rect(d, ix0, iy0, ix1, iy0 + title_h - 1, BLACK)
    close_box(d, ix1 - 6, iy0 + (title_h - 5) // 2)
    sx0, sy0, sx1, sy1 = ix0 + 2, iy0 + title_h + 2, ix1 - 2, iy1 - 2
    rect(d, sx0, sy0, sx1, sy1, WHITE)                         # sunken: light lower right
    rect(d, sx0, sy0, sx1 - 1, sy1 - 1, DARK)                  # dark upper left
    rect(d, sx0 + 1, sy0 + 1, sx1 - 1, sy1 - 1, SCREEN)
    return sx0 + 1, sy0 + 1, sx1 - 1, sy1 - 1


def icon():
    """The NeXTerm icon (M5.3 direction B, the owner's pick on 2026-12-07)."""
    box = (3, 4, 40, 39)                                      # 38 x 36
    img = soft_shadow(Image.new("RGBA", (W, H), (0, 0, 0, 0)), box, 2, 2, 0.7, SHADOW_ALPHA)
    top = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(top)
    sx0, sy0, sx1, sy1 = window(d, *box, 6)
    cy = sy0 + (sy1 - sy0 + 1 - 15) // 2
    glyph(d, sx0 + 2, cy, chevron(15, 4), WHITE)              # 11 x 15, white
    rect(d, sx0 + 15, cy + 12, sx0 + 22, cy + 14, AMBER)      # '_' 8 x 3 on the chevron's baseline
    return Image.alpha_composite(img, top)


# ---------------------------------------------------------------- TIFF writer

def premul(img):
    """Straight-alpha RGBA -> list of (r, g, b, a) floats 0..1, colour multiplied by alpha."""
    out = []
    src = img.load()
    for y in range(H):
        for x in range(W):
            r, g, b, a = src[x, y]
            f = a / 255.0
            out.append((r / 255.0 * f, g / 255.0 * f, b / 255.0 * f, f))
    return out


def quant(v, bits, cap=None):
    m = (1 << bits) - 1
    q = int(round(v * m))
    if cap is not None and q > cap:
        q = cap
    return max(0, min(m, q))


def pack(samples, bits):
    """Pack one row of samples, MSB first, padded to a byte."""
    out = bytearray()
    acc = n = 0
    for s in samples:
        acc = (acc << bits) | s
        n += bits
        while n >= 8:
            n -= 8
            out.append((acc >> n) & 0xFF)
    if n:
        out.append((acc << (8 - n)) & 0xFF)
    return bytes(out)


def grey_planes(px):
    """2-bit grey and 2-bit alpha planes (associated alpha, grey <= alpha)."""
    g_rows, a_rows = [], []
    for y in range(H):
        gs, as_ = [], []
        for x in range(W):
            r, g, b, a = px[y * W + x]
            qa = quant(a, 2)
            gs.append(quant(0.299 * r + 0.587 * g + 0.114 * b, 2, qa))
            as_.append(qa)
        g_rows.append(pack(gs, 2))
        a_rows.append(pack(as_, 2))
    return b"".join(g_rows), b"".join(a_rows)


def colour_samples(px, bits):
    """Quantised (r, g, b, a) per pixel, associated alpha, colour <= alpha."""
    out = []
    for r, g, b, a in px:
        qa = quant(a, bits)
        out.append((quant(r, bits, qa), quant(g, bits, qa), quant(b, bits, qa), qa))
    return out


def rgba_plane(px, bits):
    cs = colour_samples(px, bits)
    return b"".join(pack([v for p in cs[y * W:(y + 1) * W] for v in p], bits) for y in range(H))


def as_stored(img, bits):
    """The colour image as the TIFF stores it, back as straight-alpha RGBA (for the Mac renders)."""
    m = (1 << bits) - 1
    out = Image.new("RGBA", (W, H))
    dst = out.load()
    for i, (r, g, b, a) in enumerate(colour_samples(premul(img), bits)):
        dst[i % W, i // W] = (0, 0, 0, 0) if a == 0 else \
            tuple(min(255, int(round(v * 255.0 / a))) for v in (r, g, b)) + (int(round(a * 255.0 / m)),)
    return out


def ifd(entries, next_off, base):
    """entries: list of (tag, type, values). Returns (ifd bytes, extra data bytes); extra data follows the IFD at base."""
    fmt = {3: "H", 4: "I"}
    body = struct.pack(">H", len(entries))
    extra = b""
    data_off = base + 2 + 12 * len(entries) + 4
    for tag, typ, vals in sorted(entries):
        if typ == 5:
            raw = b"".join(struct.pack(">II", n, dn) for n, dn in vals)
        else:
            raw = b"".join(struct.pack(">" + fmt[typ], v) for v in vals)
        if len(raw) <= 4:
            body += struct.pack(">HHI", tag, typ, len(vals)) + raw.ljust(4, b"\0")
        else:
            body += struct.pack(">HHII", tag, typ, len(vals), data_off + len(extra))
            extra += raw
            if len(extra) % 2:
                extra += b"\0"
    body += struct.pack(">I", next_off)
    return body, extra


def tiff(img, bits):
    px = premul(img)
    gp, ap = grey_planes(px)
    cp = rgba_plane(px, bits)
    # Layout: header, grey plane, alpha plane, colour data, IFD 0 (+ its data), IFD 1 (+ its data).
    off_g = 8
    off_a = off_g + len(gp)
    off_c = off_a + len(ap)
    off_ifd0 = off_c + len(cp)
    off_ifd0 += off_ifd0 % 2
    res = [(72, 1)]

    def common(bps, phot, offs, counts, spp, planar):
        return [(256, 3, [W]), (257, 3, [H]), (258, 3, bps), (259, 3, [1]), (262, 3, [phot]),
                (273, 4, offs), (277, 3, [spp]), (279, 4, counts), (282, 5, res), (283, 5, res),
                (284, 3, [planar]), (296, 3, [2]), (338, 3, [1])]

    e0 = common([2, 2], 1, [off_g, off_a], [len(gp), len(ap)], 2, 2)
    e1 = common([bits] * 4, 2, [off_c], [len(cp)], 4, 1)
    # IFD 0 size is fixed by its entries; work out where IFD 1 starts.
    b0, x0 = ifd(e0, 0, off_ifd0)
    off_ifd1 = off_ifd0 + len(b0) + len(x0)
    off_ifd1 += off_ifd1 % 2
    b0, x0 = ifd(e0, off_ifd1, off_ifd0)
    b1, x1 = ifd(e1, 0, off_ifd1)
    out = bytearray(b"MM" + struct.pack(">HI", 42, off_ifd0))
    out += gp + ap + cp
    out += b"\0" * (off_ifd0 - len(out))
    out += b0 + x0
    out += b"\0" * (off_ifd1 - len(out))
    out += b1 + x1
    return bytes(out)


def main(argv):
    bits = 4
    out = os.path.join(REPO, "app", "NeXTerm.tiff")
    png = None
    i = 1
    while i < len(argv):
        a = argv[i]
        if a in ("-bits", "-o", "-png") and i + 1 < len(argv):
            v = argv[i + 1]
            if a == "-bits":
                bits = int(v)
            elif a == "-o":
                out = v
            else:
                png = v
            i += 2
        else:
            sys.exit(__doc__)
    if bits not in (4, 8):
        sys.exit(__doc__)
    img = icon()
    assert img.size == (W, H) and img.mode == "RGBA"
    with open(out, "wb") as f:
        f.write(tiff(img, bits))
    if png:
        as_stored(img, bits).save(png)


if __name__ == "__main__":
    main(sys.argv)

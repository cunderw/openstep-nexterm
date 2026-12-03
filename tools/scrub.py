#!/usr/bin/env python3
"""scrub.py: make a committable fixture from a raw ntrec recording.

Usage:
  tools/scrub.py RAW OUT [--size COLS ROWS] [--cut MS] [--resize MS COLS ROWS] [--keep-nonascii]

RAW is a recording in test/fixtures/local/ with its RAW.timing file ("MS BYTES" lines).
OUT is the fixture path without extension. The script writes OUT.in and OUT.cmds.

  --cut MS             keep only the bytes that arrived before MS milliseconds
  --resize MS C R      the recording resized the pty to C x R at MS milliseconds
  --keep-nonascii      keep every non-ASCII character in the ground state (use it only
                       when the non-ASCII text is test text, as in mac-vim-wide)

What changes: every printable text character in the ground state becomes a letter
from a fixed a..z cycle (a wide character becomes two letters), and so does the text
in OSC, DCS, APC, PM and SOS strings. What stays: spaces, control characters, every
escape and control sequence, OSC numbers and "?" queries, invalid UTF-8 bytes, and
symbols in the ranges in KEEP (box drawing, blocks, geometric shapes, dingbats,
braille, arrows and similar). So the fixture holds the sequences and the line layout,
but no words, names or paths.

The script splits the stream at the resize before it scrubs, and carries the parser
state across the split, so the byte offsets in OUT.cmds are offsets in OUT.in.
It prints only counts, never text from the stream.
"""
import sys
import unicodedata

KEEP = [
    (0x00A0, 0x00A0), (0x00B7, 0x00B7), (0x2022, 0x2022), (0x2026, 0x2026),
    (0x2190, 0x21FF), (0x2300, 0x23FF), (0x2500, 0x25FF), (0x2600, 0x27BF),
    (0x2800, 0x28FF), (0x2B00, 0x2BFF), (0xFFFD, 0xFFFD),
]


def keep(cp):
    return any(a <= cp <= b for a, b in KEEP)


def width(cp):
    if unicodedata.category(chr(cp)) in ("Mn", "Me", "Cf"):
        return 0
    return 2 if unicodedata.east_asian_width(chr(cp)) in ("W", "F") else 1


class Scrubber:
    def __init__(self, keep_nonascii=False):
        self.keep_nonascii = keep_nonascii
        self.st = "ground"
        self.k = 0          # letter cycle
        self.u = bytearray()  # partial UTF-8 sequence
        self.need = 0
        self.osc_head = True
        self.n_letters = 0
        self.n_kept = 0
        self.n_invalid = 0

    def letter(self):
        c = ord("a") + self.k % 26
        self.k += 1
        self.n_letters += 1
        return bytes([c])

    def text_char(self, seq, in_string):
        """seq: the bytes of one character (valid UTF-8 or one invalid byte)."""
        try:
            cp = ord(seq.decode("utf-8"))
        except (UnicodeDecodeError, TypeError):
            self.n_invalid += 1
            return bytes(seq)
        if not in_string and (keep(cp) or self.keep_nonascii):
            self.n_kept += 1
            return bytes(seq)
        w = 1 if in_string else width(cp)
        return b"".join(self.letter() for _ in range(w))

    def utf8(self, b, out, in_string):
        """Feed one byte >= 0x80. Returns True when it was used."""
        if self.need:
            if b & 0xC0 == 0x80:
                self.u.append(b)
                if len(self.u) == self.need:
                    out += self.text_char(bytes(self.u), in_string)
                    self.u, self.need = bytearray(), 0
                return True
            self.flush_u(out, in_string)
        if b & 0xE0 == 0xC0:
            self.u, self.need = bytearray([b]), 2
        elif b & 0xF0 == 0xE0:
            self.u, self.need = bytearray([b]), 3
        elif b & 0xF8 == 0xF0:
            self.u, self.need = bytearray([b]), 4
        else:
            out += self.text_char(bytes([b]), in_string)
        return True

    def flush_u(self, out, in_string):
        if self.need:
            # An unfinished sequence: keep its bytes as invalid bytes.
            self.n_invalid += 1
            out += bytes(self.u)
            self.u, self.need = bytearray(), 0

    def feed(self, data):
        out = bytearray()
        for b in data:
            st = self.st
            in_string = st in ("osc", "dcs_pass", "str")
            if self.need and (b < 0x80 or b & 0xC0 != 0x80):
                self.flush_u(out, in_string)
            if b in (0x18, 0x1A):
                out.append(b)
                self.st = "ground"
                continue
            if st == "ground":
                if b == 0x1B:
                    out.append(b)
                    self.st = "esc"
                elif b < 0x20 or b == 0x20 or b == 0x7F:
                    out.append(b)
                elif b < 0x7F:
                    out += self.letter()
                else:
                    self.utf8(b, out, False)
                continue
            if st in ("osc", "dcs_pass", "str"):
                if b == 0x1B:
                    out.append(b)
                    self.st = "str_esc:" + st
                elif st == "osc" and b == 0x07:
                    out.append(b)
                    self.st = "ground"
                elif st == "osc" and self.osc_head and (0x30 <= b <= 0x39 or b == 0x3B):
                    out.append(b)
                    if b == 0x3B:
                        self.osc_head = False
                elif b in (0x3B, 0x3F) or b < 0x21 or b == 0x7F:
                    out.append(b)
                    self.osc_head = False
                elif b < 0x7F:
                    out += self.letter()
                    self.osc_head = False
                else:
                    self.utf8(b, out, True)
                continue
            if st.startswith("str_esc:"):
                if b == 0x5C:
                    out.append(b)
                    self.st = "ground"
                    continue
                # ESC without a backslash ends the string; b continues that escape.
                st = self.st = "esc"
            # escape and control sequences are kept byte for byte
            out.append(b)
            if b == 0x1B:
                self.st = "esc"
                continue
            if st == "esc":
                if b == 0x5B:
                    self.st = "csi"
                elif b == 0x5D:
                    self.st, self.osc_head = "osc", True
                elif b == 0x50:
                    self.st = "dcs"
                elif b in (0x58, 0x5E, 0x5F):
                    self.st = "str"
                elif 0x20 <= b <= 0x2F:
                    self.st = "esc_inter"
                elif 0x30 <= b <= 0x7E:
                    self.st = "ground"
            elif st == "esc_inter":
                if 0x30 <= b <= 0x7E:
                    self.st = "ground"
            elif st == "csi":
                if 0x40 <= b <= 0x7E:
                    self.st = "ground"
            elif st == "dcs":
                if 0x40 <= b <= 0x7E:
                    self.st = "dcs_pass"
        return bytes(out)


def offset_before(timing, ms):
    n = 0
    for line in open(timing):
        t, b = map(int, line.split())
        if t >= ms:
            break
        n += b
    return n


def main():
    args = sys.argv[1:]
    if len(args) < 2:
        print(__doc__, file=sys.stderr)
        sys.exit(64)
    raw, out = args[0], args[1]
    cols, rows, cut, resize, keep_na = 80, 24, None, None, False
    i = 2
    while i < len(args):
        if args[i] == "--size":
            cols, rows = int(args[i + 1]), int(args[i + 2])
            i += 3
        elif args[i] == "--cut":
            cut = int(args[i + 1])
            i += 2
        elif args[i] == "--keep-nonascii":
            keep_na = True
            i += 1
        elif args[i] == "--resize":
            resize = (int(args[i + 1]), int(args[i + 2]), int(args[i + 3]))
            i += 4
        else:
            sys.exit("scrub.py: unknown option " + args[i])
    data = open(raw, "rb").read()
    end = offset_before(raw + ".timing", cut) if cut is not None else len(data)
    parts = []
    if resize:
        split = offset_before(raw + ".timing", resize[0])
        parts = [(data[:split], (resize[1], resize[2])), (data[split:end], None)]
    else:
        parts = [(data[:end], None)]
    s = Scrubber(keep_na)
    outb = bytearray()
    cmds = ["size %d %d" % (cols, rows)]
    for chunk, rs in parts:
        sc = s.feed(chunk)
        outb += sc
        cmds.append("feed %d" % len(sc))
        if rs:
            cmds.append("resize %d %d" % rs)
    tail = bytearray()
    s.flush_u(tail, False)
    if tail:
        outb += tail
        cmds[-1] = "feed %d" % (int(cmds[-1].split()[1]) + len(tail))
    open(out + ".in", "wb").write(outb)
    open(out + ".cmds", "w").write("\n".join(cmds) + "\n")
    print("scrub: %s: %d of %d bytes in, %d bytes out, %d letters replaced, %d symbols kept, %d invalid bytes kept"
          % (out.split("/")[-1], end, len(data), len(outb), s.n_letters, s.n_kept, s.n_invalid))


main()

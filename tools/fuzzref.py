#!/usr/bin/env python3
"""fuzzref.py: random streams through the core and tmux (a differential fuzz).

Usage: tools/fuzzref.py [-n COUNT] [-s SEED] [-o DIR]
       tools/fuzzref.py -m DIR NAME      shrink failing stream NAME to the fewest operations

It writes COUNT random fixtures (NAME.in, NAME.cmds, MANIFEST) to DIR (default: a
new folder in /tmp) and runs tools/refcheck.py --fix DIR -v on them. The streams use
only the operations where the core and tmux should agree: it leaves out the
REFGAPS.txt cases (REP, BS, custom tab stops, DEC graphics, resize, ?47, IRM).
A failing stream can become a fixture: copy its .in and .cmds to test/fixtures.

The generator runs each stream through the core (obj/libnt.dylib, make obj/libnt.dylib)
to stay out of the states where xterm and tmux differ on purpose (REFGAPS.txt):
after an operation that leaves the cursor in the last column it adds a CR (pending
wrap); after IL and DL it adds a CR (cursor column); it sends no IL or DL while a
scroll region is set, no DECSTBM in origin mode, no DECOM that does not change the
mode, no DECRC on the alternate screen or after leaving it, no ICH larger than half
the room left (a tmux bug), and it enters the alternate screen only when it is not in
it (alt-twice) and leaves it only when it is in it.
"""
import ctypes
import importlib.util
import json
import os
import random
import subprocess
import sys
import tempfile

WIDE = ["一", "二", "Ａ", "\U0001F600", "あ"]


def op(r, cols, rows):
    k = r.randrange(40)
    n = lambda hi=None: r.randrange(0, (hi or max(cols, rows)) + 3)
    if k < 10:
        return "".join(r.choice("abcdefghijklmnopqrstuvwxyz0123456789 ") for _ in range(r.randrange(1, 16)))
    if k == 10:
        return r.choice(WIDE) * r.randrange(1, 4)
    if k == 11:
        return r.choice(["\r", "\n", "\r\n", "\t"])
    if k == 12:
        return "\x1b[%d;%dH" % (n(rows), n(cols))
    if k == 13:
        return "\x1b[%d%s" % (n(), r.choice("ABCDEFGd`"))
    if k == 14:
        return "\x1b[%dJ" % r.randrange(3)
    if k == 15:
        return "\x1b[%dK" % r.randrange(3)
    if k == 16:
        return "\x1b[%d%s" % (n(), r.choice("@PX"))
    if k == 17:
        return "\x1b[%d%s" % (n(rows), r.choice("LM"))
    if k == 18:
        a = r.randrange(1, rows + 2)
        return "\x1b[%d;%dr" % (a, r.randrange(1, rows + 2))
    if k == 19:
        return "\x1b[r"
    if k == 20:
        return "\x1b[%d%s" % (n(rows), r.choice("ST"))
    if k == 21:
        return r.choice(["\x1bD", "\x1bM", "\x1bE"])
    if k == 22:
        return "\x1b[%sm" % ";".join(str(r.choice([0, 1, 4, 7, 31, 42, 39, 49])) for _ in range(r.randrange(1, 3)))
    if k == 23:
        return r.choice(["\x1b7", "\x1b8"])
    if k == 24:
        return r.choice(["\x1b[?1049h", "\x1b[?1049l"])
    if k == 25:
        return r.choice(["\x1b[?6h", "\x1b[?6l"])
    if k == 26:
        return r.choice(["\x1b[?7l", "\x1b[?7h"])
    return "".join(r.choice("abcdefghijklmnopqrstuvwxyz") for _ in range(r.randrange(1, 6)))


def load_refcheck():
    here = os.path.dirname(os.path.abspath(__file__))
    spec = importlib.util.spec_from_file_location("refcheck", os.path.join(here, "refcheck.py"))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def shrink(d, name):
    rc = load_refcheck()
    rc.FIX = os.path.abspath(d)
    data = json.load(open(os.path.join(d, name + ".ops")))
    cols, rows = data["size"]
    ops = data["ops"]

    core = Core()

    def differs(sub):
        if not core.valid(sub, cols, rows):
            return False
        open(os.path.join(d, "min.in"), "wb").write("".join(sub).encode("utf-8"))
        open(os.path.join(d, "min.cmds"), "w").write("size %d %d\n" % (cols, rows))
        return bool(rc.check("min")[1])

    if not differs(ops):
        print("fuzzref: %s does not differ" % name)
        return
    n = 2
    while len(ops) >= 2:
        chunk = max(1, len(ops) // n)
        done = False
        for i in range(0, len(ops), chunk):
            sub = ops[:i] + ops[i + chunk:]
            if sub and differs(sub):
                ops, n, done = sub, max(n - 1, 2), True
                break
        if not done:
            if chunk == 1:
                break
            n = min(len(ops), n * 2)
    differs(ops)
    print("fuzzref: %s shrinks to %d operations (size %dx%d), saved as %s/min.in:" % (name, len(ops), cols, rows, d))
    print("  " + "".join(ops).encode("unicode_escape").decode("ascii"))
    for k, text in rc.check("min")[1]:
        print("  %-6s %s" % (k, text))


class TabSpans:
    """A shadow core that finds the operations that cut a tab span (REFGAPS: tab-erase).

    Each tab prints one private-use marker per column it crosses, a new marker for
    each tab. Scrolls, IL, DL and ICH move the markers with the cells. feed() returns
    False when the operation leaves part of a span (some markers of one tab gone, some
    left), and then drops the operation from the shadow. The real core keeps no tab
    cells, so it cannot tell.
    """

    BASE = 0xE000

    def __init__(self, lib, cols, rows):
        self.lib, self.cols, self.rows = lib, cols, rows
        lib.nt_row.restype = ctypes.c_void_p
        lib.nt_row.argtypes = [ctypes.c_void_p, ctypes.c_int]
        self.fed = []
        self._start()

    def _start(self):
        self.t = self.lib.nt_new(self.cols, self.rows)
        self.next = 0

    def _count(self):
        counts = {}
        for y in range(self.rows):
            cells = memoryview(ctypes.string_at(self.lib.nt_row(self.t, y), self.cols * 16)).cast("I")
            for ch in cells[0::4]:
                if ch >= self.BASE and ch < self.BASE + self.next:
                    counts[ch] = counts.get(ch, 0) + 1
        return counts

    def _put(self, b):
        self.lib.nt_feed(self.t, b, len(b))

    def raw(self, b):
        """Feed bytes that cannot cut a span (the CR that fuzzref adds)."""
        self.fed.append(b)
        self._put(b)

    def feed(self, b):
        before = self._count() if self.next else {}
        if b == b"\t":
            x, y = ctypes.c_int(), ctypes.c_int()
            self.lib.nt_cursor(self.t, ctypes.byref(x), ctypes.byref(y))
            end = min((x.value // 8 + 1) * 8, self.cols - 1)
            if end > x.value:
                self._put(chr(self.BASE + self.next).encode("utf-8") * (end - x.value))
                self.next += 1
        else:
            self._put(b)
        after = self._count() if before else {}
        if not any(0 < after.get(k, 0) < n for k, n in before.items()):
            self.fed.append(b)
            return True
        old = self.fed
        self.lib.nt_free(self.t)
        self._start()
        self.fed = []
        for f in old:
            self.feed(f)
        return False

    def close(self):
        self.lib.nt_free(self.t)


class Core:
    def __init__(self):
        here = os.path.dirname(os.path.abspath(__file__))
        self.lib = ctypes.CDLL(os.path.join(here, "..", "obj", "libnt.dylib"))
        self.lib.nt_new.restype = ctypes.c_void_p
        self.lib.nt_new.argtypes = [ctypes.c_int, ctypes.c_int]
        self.lib.nt_free.argtypes = [ctypes.c_void_p]
        self.lib.nt_feed.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
        self.lib.nt_cursor.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_int), ctypes.POINTER(ctypes.c_int)]
        self.lib.nt_mode.argtypes = [ctypes.c_void_p, ctypes.c_int]

    def valid(self, ops, cols, rows):
        """True when the ops keep out of the REFGAPS states (for the shrinker)."""
        t = self.lib.nt_new(cols, rows)
        x, y = ctypes.c_int(), ctypes.c_int()
        ok, region, left_alt = True, False, False
        tabs = TabSpans(self.lib, cols, rows)
        for o in ops:
            origin = self.lib.nt_mode(t, 3)
            alt = self.lib.nt_mode(t, 6)
            if o == "\x1b[?1049l" and not alt or o == "\x1b8" and (alt or left_alt):
                ok = False
            if o == "\x1b[?1049h" and alt:
                ok = False
            if o == "\x1b7":
                left_alt = False
            if o == "\x1b[?1049l":
                left_alt = True
            if o.startswith("\x1b[") and o.rstrip("\r").endswith("@"):
                self.lib.nt_cursor(t, ctypes.byref(x), ctypes.byref(y))
                if int(o.rstrip("\r")[2:-1] or 1) * 2 > cols - x.value:
                    ok = False
            if (o == "\x1b[?6h" and origin) or (o == "\x1b[?6l" and not origin):
                ok = False
            if o.startswith("\x1b[") and o.endswith("r"):
                ok = ok and not origin
                region = o != "\x1b[r"
            if o.startswith("\x1b[") and o.rstrip("\r")[-1:] in ("L", "M") and region:
                ok = False
            b = o.encode("utf-8")
            body = b[:-1] if b.endswith(b"\r") and len(b) > 1 else b
            ok = tabs.feed(body) and ok
            self.lib.nt_feed(t, body, len(body))
            self.lib.nt_cursor(t, ctypes.byref(x), ctypes.byref(y))
            if x.value == cols - 1 and body is b:
                ok = False
            if body is not b:
                self.lib.nt_feed(t, b"\r", 1)
                tabs.raw(b"\r")
        tabs.close()
        self.lib.nt_free(t)
        return ok

    def stream(self, r, cols, rows, count):
        t = self.lib.nt_new(cols, rows)
        ops = []
        x, y = ctypes.c_int(), ctypes.c_int()
        region = left_alt = False
        tabs = TabSpans(self.lib, cols, rows)
        for _ in range(count):
            o = op(r, cols, rows)
            origin = self.lib.nt_mode(t, 3)
            if o == "\x1b[?1049l" and not self.lib.nt_mode(t, 6):
                continue
            if o == "\x1b[?1049h" and self.lib.nt_mode(t, 6):
                continue
            if o == "\x1b8" and (self.lib.nt_mode(t, 6) or left_alt):
                continue
            if o == "\x1b7":
                left_alt = False
            if o == "\x1b[?1049l":
                left_alt = True
            if o.startswith("\x1b[") and o.endswith("@"):
                self.lib.nt_cursor(t, ctypes.byref(x), ctypes.byref(y))
                if int(o[2:-1] or 1) * 2 > cols - x.value:
                    continue
            if (o == "\x1b[?6h" and origin) or (o == "\x1b[?6l" and not origin):
                continue
            if o.startswith("\x1b[") and o.endswith("r"):
                if origin:
                    continue
                region = o != "\x1b[r"
            if o.startswith("\x1b[") and (o.endswith("L") or o.endswith("M")):
                if region:
                    continue
                o += "\r"
            b = o.encode("utf-8")
            if not tabs.feed(b):
                continue
            self.lib.nt_feed(t, b, len(b))
            self.lib.nt_cursor(t, ctypes.byref(x), ctypes.byref(y))
            if x.value == cols - 1:
                o += "\r"
                self.lib.nt_feed(t, b"\r", 1)
                tabs.raw(b"\r")
            ops.append(o)
        tabs.close()
        self.lib.nt_free(t)
        return ops


def main():
    a = sys.argv[1:]
    if "-m" in a:
        i = a.index("-m")
        shrink(a[i + 1], a[i + 2])
        return
    count = int(a[a.index("-n") + 1]) if "-n" in a else 100
    seed = int(a[a.index("-s") + 1]) if "-s" in a else 1
    out = a[a.index("-o") + 1] if "-o" in a else tempfile.mkdtemp(prefix="ntfuzz-")
    os.makedirs(out, exist_ok=True)
    names = []
    core = Core()
    for i in range(count):
        r = random.Random(seed * 100003 + i)
        cols, rows = r.choice([(10, 5), (20, 8), (80, 24), (7, 3), (13, 6)])
        ops = core.stream(r, cols, rows, r.randrange(10, 80))
        s = "".join(ops)
        name = "fz%d-%d" % (seed, i)
        json.dump({"size": [cols, rows], "ops": ops}, open(os.path.join(out, name + ".ops"), "w"))
        open(os.path.join(out, name + ".in"), "wb").write(s.encode("utf-8"))
        open(os.path.join(out, name + ".cmds"), "w").write("size %d %d\n" % (cols, rows))
        names.append(name)
    open(os.path.join(out, "MANIFEST"), "w").write("\n".join(names) + "\n")
    print("fuzzref: %d streams in %s" % (count, out))
    here = os.path.dirname(os.path.abspath(__file__))
    sys.exit(subprocess.run([sys.executable, os.path.join(here, "refcheck.py"), "--fix", out, "-v"]).returncode)


main()

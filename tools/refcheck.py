#!/usr/bin/env python3
"""refcheck.py: compare the core's screen with tmux, the reference emulator.

Usage: tools/refcheck.py [-v] [--fix DIR] [NAME ...]
       (default: every fixture in test/fixtures/MANIFEST; --fix DIR uses DIR/MANIFEST
       and no REFGAPS file, as tools/fuzzref.py does)

For each fixture it plays the same byte stream into a tmux pane of the same size
(stty -opost -echo, so LF stays LF), with the same resizes, then compares:
  - the text rows (capture-pane -p, tabs expanded, trailing spaces removed) with the
    "row" lines of `obj/run_tests -d NAME`, and
  - the cursor position (#{cursor_x},#{cursor_y}).
Both texts are compared in Unicode NFC: the core keeps one code point per cell and
composes a base and a mark (e + U+0301 is U+00E9); tmux keeps the mark after the base.
A difference that test/REFGAPS.txt lists ("NAME ROW|cursor|* reason") is a known gap.
Any other difference fails the run (exit 1). -v prints the differing rows.

The fixtures in git hold no private text (scrubbed recordings and hand fixtures),
so -v output is safe to show. Never run this on a raw recording.
Needs: tmux 3.x in /opt/homebrew/bin or on PATH; `make obj/run_tests` first.
"""
import concurrent.futures
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unicodedata

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
FIX = os.path.join(ROOT, "test", "fixtures")
RUN = os.path.join(ROOT, "obj", "run_tests")
TMUX = "/opt/homebrew/bin/tmux" if os.path.exists("/opt/homebrew/bin/tmux") else shutil.which("tmux")
MARK = re.compile(rb"\x1b\]9999;(\d+);(\d+)\x07")


def stream_of(name):
    """Returns (cols, rows, [(bytes, resize-or-None), ...])."""
    vt = os.path.join(FIX, name + ".vt")
    if os.path.exists(vt):
        cols, rows = 80, 24
        for line in open(vt, encoding="utf-8"):
            m = re.match(r"%size (\d+) (\d+)", line)
            if m:
                cols, rows = int(m.group(1)), int(m.group(2))
                break
        data = subprocess.run([RUN, "-f", FIX, "-b", name], capture_output=True, check=True).stdout
        parts, pos = [], 0
        for m in MARK.finditer(data):
            parts.append((data[pos:m.start()], (int(m.group(1)), int(m.group(2)))))
            pos = m.end()
        parts.append((data[pos:], None))
        return cols, rows, parts
    data = open(os.path.join(FIX, name + ".in"), "rb").read()
    cols, rows, parts, off = 80, 24, [], 0
    cmds = os.path.join(FIX, name + ".cmds")
    pending = None
    if os.path.exists(cmds):
        for line in open(cmds):
            f = line.split()
            if not f:
                continue
            if f[0] == "size":
                cols, rows = int(f[1]), int(f[2])
            elif f[0] == "feed":
                n = int(f[1])
                parts.append((data[off:off + n], None))
                off += n
            elif f[0] == "resize":
                if parts:
                    parts[-1] = (parts[-1][0], (int(f[1]), int(f[2])))
                else:
                    parts.append((b"", (int(f[1]), int(f[2]))))
    if off < len(data) or not parts:
        parts.append((data[off:], None))
    return cols, rows, parts


def ours(name):
    out = subprocess.run([RUN, "-f", FIX, "-d", name], capture_output=True, check=True).stdout.decode("utf-8")
    rows, cur, size = [], None, None
    for line in out.split("\n"):
        m = re.match(r"size (\d+)x(\d+) cursor (\d+),(\d+)", line)
        if m:
            size = (int(m.group(1)), int(m.group(2)))
            cur = (int(m.group(4)), int(m.group(3)))
        m = re.match(r"row (\d+) \|(.*)\|$", line)
        if m:
            rows.append(m.group(2).rstrip(" "))
    return size, rows, cur


def theirs(name, cols, rows, parts):
    sock = "ntref-%d-%s" % (os.getpid(), re.sub(r"[^A-Za-z0-9]", "", name))
    tmp = tempfile.mkdtemp(prefix="ntref-")
    T = [TMUX, "-L", sock, "-f", os.path.join(tmp, "conf")]
    with open(os.path.join(tmp, "conf"), "w") as f:
        f.write("set -g status off\nset -g history-limit 100\nset -g window-size manual\n")
    script = ["stty -opost -echo"]
    for i, (chunk, _) in enumerate(parts):
        p = os.path.join(tmp, "p%d" % i)
        open(p, "wb").write(chunk)
        script.append("cat %s; tmux wait-for -S done%d; tmux wait-for go%d" % (p, i, i))
    script.append("sleep 600")
    open(os.path.join(tmp, "run.sh"), "w").write("\n".join(script) + "\n")
    try:
        subprocess.run(T + ["-u", "new-session", "-d", "-x", str(cols), "-y", str(rows),
                            "sh " + os.path.join(tmp, "run.sh")], check=True)
        for i, (_, rs) in enumerate(parts):
            subprocess.run(T + ["wait-for", "done%d" % i], check=True, timeout=30)
            time.sleep(0.25)
            if rs:
                subprocess.run(T + ["resize-window", "-x", str(rs[0]), "-y", str(rs[1])], check=True)
                cols, rows = rs
                time.sleep(0.25)
            subprocess.run(T + ["wait-for", "-S", "go%d" % i], check=True)
        time.sleep(0.2)
        info = subprocess.run(T + ["display", "-p", "#{pane_width} #{pane_height} #{cursor_x} #{cursor_y}"],
                              capture_output=True, text=True, check=True).stdout.split()
        cap = subprocess.run(T + ["capture-pane", "-p", "-t", "0"], capture_output=True, check=True).stdout
    finally:
        subprocess.run(T + ["kill-server"], stderr=subprocess.DEVNULL)
        shutil.rmtree(tmp, ignore_errors=True)
    pw, ph, cx, cy = map(int, info)
    lines = cap.decode("utf-8", errors="replace").split("\n")[:ph]
    lines = [expand(l, pw).rstrip(" ") for l in lines] + [""] * (ph - len(lines))
    return (pw, ph), lines, (min(cx, pw - 1), cy)


def expand(line, width):
    """Expand the HT that capture-pane prints, with default stops clipped at the last column."""
    out = []
    col = 0
    for ch in line:
        if ch == "\t":
            stop = min((col // 8 + 1) * 8, width - 1)
            out.append(" " * max(stop - col, 0))
            col = max(stop, col)
        else:
            out.append(ch)
            col += 2 if ord(ch) >= 0x1100 and __import__("unicodedata").east_asian_width(ch) in ("W", "F") else 1
    return "".join(out)


def gaps():
    g = {}
    p = os.path.join(ROOT, "test", "REFGAPS.txt")
    if os.path.exists(p):
        for line in open(p, encoding="utf-8"):
            f = line.split(None, 2)
            if len(f) >= 2 and not line.startswith("#") and not line.startswith(" "):
                g.setdefault(f[0], set()).add(f[1])
    return g


def check(name):
    cols, rows, parts = stream_of(name)
    size, mine, mcur = ours(name)
    tsize, tm, tcur = theirs(name, cols, rows, parts)
    diffs = []
    if size != tsize:
        diffs.append(("size", "ours %dx%d tmux %dx%d" % (size + tsize)))
    for y in range(min(len(mine), len(tm))):
        if unicodedata.normalize("NFC", mine[y]) != unicodedata.normalize("NFC", tm[y]):
            diffs.append((str(y), "ours |%s|\n      tmux |%s|" % (mine[y], tm[y])))
    if mcur != tcur:
        diffs.append(("cursor", "ours %d,%d tmux %d,%d (x,y)" % (mcur + tcur)))
    return name, diffs


def main():
    global FIX
    argv = sys.argv[1:]
    use_gaps = True
    if "--fix" in argv:
        i = argv.index("--fix")
        FIX = os.path.abspath(argv[i + 1])
        del argv[i:i + 2]
        use_gaps = False
    args = [a for a in argv if a != "-v"]
    verbose = "-v" in argv
    if not TMUX:
        sys.exit("refcheck: no tmux")
    names = args or [l.split()[0] for l in open(os.path.join(FIX, "MANIFEST"))
                     if l.strip() and not l.startswith("#")]
    known = gaps() if use_gaps else {}
    bad = ok = gapped = 0
    with concurrent.futures.ThreadPoolExecutor(6) as ex:
        for name, diffs in ex.map(check, names):
            g = known.get(name, set())
            open_ = [d for d in diffs if d[0] not in g and "*" not in g]
            if not diffs:
                ok += 1
                print("OK   %s" % name)
            elif not open_:
                gapped += 1
                print("GAP  %s (%s, listed in REFGAPS.txt)" % (name, " ".join(d[0] for d in diffs)))
            else:
                bad += 1
                print("DIFF %s: %s" % (name, " ".join(d[0] for d in open_)))
                if verbose:
                    for k, text in open_[:8]:
                        print("  %-6s %s" % (k, text))
    print("refcheck: %d match, %d known gaps, %d differ (of %d fixtures)" % (ok, gapped, bad, len(names)))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()

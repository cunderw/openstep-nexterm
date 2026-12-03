#!/usr/bin/env python3
"""macrec.py: record a program's output on the Mac, for fixtures (like tools/ntrec.c in the guest).

Usage: tools/macrec.py -s COLSxROWS -o OUT [-e NAME=VALUE ...] -i SCRIPT -- PROGRAM [ARGS...]

The program runs on a new pty with TERM=xterm-256color, LANG=en_US.UTF-8 and an empty
HOME in a new temporary folder, so no shell or editor start files of the user load.
Output goes to OUT (raw bytes), OUT.timing ("MS BYTES" per read) and OUT.log ("MS VERB").
The core (obj/libnt.dylib) reads the same output and answers the program's queries
(DA1, DA2, DSR, DECRQM, XTVERSION, OSC 10/11), as NeXTerm would.

SCRIPT verbs, one per line: "sleep MS", "send TEXT" (C escapes: \\e \\r \\n \\t \\xHH),
"resize COLS ROWS", "end MS" (wait at most MS for the program to exit, then SIGHUP).
Recordings can hold private data. Write OUT under test/fixtures/local/ (git ignores it)
and commit only what tools/scrub.py makes from it.
"""
import ctypes
import fcntl
import os
import pty
import select
import signal
import struct
import sys
import tempfile
import termios
import time

HERE = os.path.dirname(os.path.abspath(__file__))


def unescape(s):
    return s.encode("utf-8").decode("unicode_escape").replace("\\e", "\x1b").encode("latin-1")


def main():
    a = sys.argv[1:]
    if "--" not in a:
        sys.exit(__doc__)
    cmd = a[a.index("--") + 1:]
    a = a[:a.index("--")]
    cols, rows, out, script, env = 80, 24, None, None, {}
    i = 0
    while i < len(a):
        if a[i] == "-s":
            cols, rows = map(int, a[i + 1].split("x"))
        elif a[i] == "-o":
            out = a[i + 1]
        elif a[i] == "-i":
            script = a[i + 1]
        elif a[i] == "-e":
            k, v = a[i + 1].split("=", 1)
            env[k] = v
        else:
            sys.exit("macrec: unknown option " + a[i])
        i += 2
    lib = ctypes.CDLL(os.path.join(HERE, "..", "obj", "libnt.dylib"))
    lib.nt_new.restype = ctypes.c_void_p
    lib.nt_feed.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
    lib.nt_reply.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
    lib.nt_resize.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
    term = lib.nt_new(cols, rows)
    home = tempfile.mkdtemp(prefix="macrec-")
    e = {"TERM": "xterm-256color", "LANG": "en_US.UTF-8", "HOME": home, "PATH": "/usr/bin:/bin:/opt/homebrew/bin",
         "COLORTERM": "truecolor", "SHELL": "/bin/sh", "TERM_PROGRAM": "NeXTerm"}
    e.update(env)
    pid, fd = pty.fork()
    if pid == 0:
        fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        os.chdir(home)
        os.execvpe(cmd[0], cmd, e)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    t0 = time.time()
    raw, timing, log = open(out, "wb"), open(out + ".timing", "w"), open(out + ".log", "w")
    ms = lambda: int((time.time() - t0) * 1000)
    done = [False]

    def pump(until):
        while time.time() < until and not done[0]:
            r, _, _ = select.select([fd], [], [], max(0.0, min(0.05, until - time.time())))
            if not r:
                continue
            try:
                b = os.read(fd, 65536)
            except OSError:
                b = b""
            if not b:
                done[0] = True
                log.write("%d child-exit\n" % ms())
                return
            raw.write(b)
            timing.write("%d %d\n" % (ms(), len(b)))
            lib.nt_feed(term, b, len(b))
            buf = ctypes.create_string_buffer(4096)
            n = lib.nt_reply(term, buf, 4096)
            if n > 0:
                os.write(fd, buf.raw[:n])
                log.write("%d answer %d bytes\n" % (ms(), n))

    for line in open(script):
        f = line.rstrip("\n").split(" ", 1)
        if not f[0] or f[0].startswith("#"):
            continue
        log.write("%d %s\n" % (ms(), f[0]))
        if f[0] == "sleep":
            pump(time.time() + int(f[1]) / 1000)
        elif f[0] == "send":
            os.write(fd, unescape(f[1]))
        elif f[0] == "resize":
            c, r = map(int, f[1].split())
            fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", r, c, 0, 0))
            lib.nt_resize(term, c, r)
            os.kill(pid, signal.SIGWINCH)
        elif f[0] == "end":
            pump(time.time() + int(f[1]) / 1000)
            break
    if not done[0]:
        os.kill(pid, signal.SIGHUP)
        pump(time.time() + 1)
    try:
        os.waitpid(pid, 0)
    except ChildProcessError:
        pass
    log.write("%d end bytes %d\n" % (ms(), raw.tell()))
    raw.close()
    timing.close()
    log.close()
    print("macrec: %s: %d bytes" % (os.path.basename(out), os.path.getsize(out)))


main()

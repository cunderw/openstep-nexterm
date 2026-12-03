#!/usr/bin/env python3
"""seqtally.py: count the control sequences in raw terminal recordings (from ntrec).

Usage: tools/seqtally.py NAME=FILE.raw [NAME=FILE.raw ...]

It prints one table per recording, then a merged table. It prints only sequence
names, mode numbers, OSC numbers and code point numbers, never text from the stream,
because a recording can hold account data.

The parser is a VT500 state machine (after Paul Williams). It does not treat bytes
0x80-0x9F as C1 controls, because the streams are UTF-8.
"""
import collections
import re
import sys
import unicodedata

QUERY_CSI = {
    ("", "c"): "DA1", ("0", "c"): "DA1", (">", "c"): "DA2", (">0", "c"): "DA2", ("=", "c"): "DA3",
    ("5", "n"): "DSR 5n status", ("6", "n"): "CPR 6n cursor position", ("?6", "n"): "DECXCPR ?6n",
    ("?996", "n"): "colour scheme ?996n", ("?u", ""): "kitty keyboard query",
}

C0 = {0x07: "BEL", 0x08: "BS", 0x09: "HT", 0x0A: "LF", 0x0B: "VT", 0x0C: "FF", 0x0D: "CR",
      0x0E: "SO", 0x0F: "SI", 0x00: "NUL"}


def digits(s):
    """True if s is one or more ASCII digits (str.isdigit also accepts other digits)."""
    return re.fullmatch("[0-9]+", s) is not None


def sgr_items(params):
    """Split SGR parameters into named items (38;5;N -> '38;5', 38;2;R;G;B -> '38;2')."""
    if params == "":
        return ["0 (empty)"]
    out = []
    p = params.split(";")
    i = 0
    while i < len(p):
        v = p[i]
        if ":" in v:
            head = v.split(":")
            out.append(head[0] + ":" + (head[1] if len(head) > 1 else "") + " (colon form)")
            i += 1
            continue
        if v in ("38", "48", "58") and i + 1 < len(p):
            if p[i + 1] == "5":
                out.append(v + ";5")
                i += 3
                continue
            if p[i + 1] == "2":
                out.append(v + ";2")
                i += 5
                continue
        out.append(v if v != "" else "0")
        i += 1
    return out


class Tally:
    def __init__(self):
        self.c = collections.Counter()
        self.cp = collections.Counter()
        self.queries = collections.Counter()
        self.max_row = 0
        self.max_col = 0
        self.stbm = collections.Counter()

    def add(self, key, n=1):
        self.c[key] += n


def scan(data, t):
    st = "ground"
    params = ""
    inter = ""
    strbuf = bytearray()
    kind = ""
    i = 0
    n = len(data)
    text = data.decode("utf-8", errors="replace")
    # Code points: count non-ASCII characters from the decoded stream.
    for ch in text:
        if ord(ch) >= 0x80:
            t.cp[ord(ch)] += 1
    if 0xFFFD in t.cp and b"\xef\xbf\xbd" not in data:
        t.add("invalid UTF-8 bytes (shown as U+FFFD below)", t.cp[0xFFFD])
    while i < n:
        b = data[i]
        i += 1
        if b == 0x18 or b == 0x1A:
            if st != "ground":
                t.add("cancelled sequence (CAN/SUB)")
            st = "ground"
            continue
        if b == 0x1B:
            if st in ("osc", "dcs", "str"):
                # ESC inside a string: ST if followed by backslash.
                if i < n and data[i] == 0x5C:
                    i += 1
                    finish_string(kind, strbuf, "ST", t)
                    st = "ground"
                    continue
                finish_string(kind, strbuf, "ESC (no ST)", t)
            st = "esc"
            inter = ""
            continue
        if st == "ground":
            if b < 0x20 or b == 0x7F:
                t.add("C0 " + C0.get(b, "0x%02X" % b))
            continue
        if st == "esc":
            if 0x20 <= b <= 0x2F:
                inter += chr(b)
                continue
            if b == 0x5B and not inter:
                st, params, inter = "csi", "", ""
                continue
            if b == 0x5D and not inter:
                st, kind, strbuf = "osc", "OSC", bytearray()
                continue
            if b == 0x50 and not inter:
                st, kind, strbuf = "dcs", "DCS", bytearray()
                continue
            if b in (0x58, 0x5E, 0x5F) and not inter:
                st, kind, strbuf = "str", {0x58: "SOS", 0x5E: "PM", 0x5F: "APC"}[b], bytearray()
                continue
            if 0x30 <= b <= 0x7E:
                t.add("ESC " + (inter + " " if inter else "") + chr(b))
                st = "ground"
                continue
            if b < 0x20:
                t.add("C0 " + C0.get(b, "0x%02X" % b))
                continue
            st = "ground"
            continue
        if st == "csi":
            if 0x30 <= b <= 0x3F:
                params += chr(b)
                continue
            if 0x20 <= b <= 0x2F:
                inter += chr(b)
                continue
            if 0x40 <= b <= 0x7E:
                finish_csi(params, inter, chr(b), t)
                st = "ground"
                continue
            if b < 0x20:
                t.add("C0 " + C0.get(b, "0x%02X" % b) + " (inside CSI)")
                continue
            t.add("bad CSI byte")
            st = "ground"
            continue
        if st in ("osc", "dcs", "str"):
            if b == 0x07 and st == "osc":
                finish_string(kind, strbuf, "BEL", t)
                st = "ground"
                continue
            if len(strbuf) < 64:
                strbuf.append(b)
            continue
    if st != "ground":
        t.add("unfinished sequence at end")


def finish_csi(params, inter, final, t):
    prefix = params[0] if params[:1] in ("?", ">", "<", "=") else ""
    body = params[len(prefix):]
    if prefix or inter:
        name = "CSI " + prefix + body + inter + final
    else:
        name = "CSI " + ("Ps " if body else "") + final
    if final in "hl" and prefix == "?":
        for m in body.split(";"):
            t.add("DEC%s ?%s" % ("SET" if final == "h" else "RST", m))
        return
    if final in "hl" and prefix == "":
        for m in body.split(";"):
            t.add("%s %s (ANSI mode)" % ("SM" if final == "h" else "RM", m))
        return
    if final == "m" and prefix == "?":
        t.queries["XTQMODKEYS CSI ?%sm" % body] += 1
    if final == "m" and prefix == "" and inter == "":
        t.add("CSI m (SGR)")
        for it in sgr_items(body):
            t.add("SGR " + it)
        return
    if final == "H" or final == "f":
        parts = (body.split(";") + ["", ""])[:2]
        if all(p == "" or digits(p) for p in parts):
            t.max_row = max(t.max_row, int(parts[0] or 1))
            t.max_col = max(t.max_col, int(parts[1] or 1))
        else:
            t.add("CUP with non-digit parameters")
    if final == "r" and prefix == "":
        t.stbm[body] += 1
    if final == "p" and inter == "$":
        t.queries["DECRQM %s%s$p" % (prefix, body)] += 1
    if final == "q" and prefix == ">":
        t.queries["XTVERSION CSI >%sq" % body] += 1
    if final == "q" and inter == " ":
        t.add("DECSCUSR %s" % (body or "0"))
        return
    if final == "t" and body.split(";")[0] in ("11", "13", "14", "15", "16", "18", "19", "20", "21"):
        t.queries["XTWINOPS %st" % body] += 1
    key = (prefix + body, final) if final in "cn" else None
    if key in QUERY_CSI:
        t.queries[QUERY_CSI[key] + " (CSI %s%s)" % (prefix + body, final)] += 1
    if prefix == "?" and final == "u":
        t.queries["kitty keyboard query CSI ?u"] += 1
    if final == "u" and prefix in (">", "<", "="):
        t.add("kitty keyboard CSI %s%su" % (prefix, body))
        return
    t.add(name + ("  [%s]" % body if final in "JKXPM@LStTrgnc" and body and not (prefix or inter) else ""))


def finish_string(kind, buf, term, t):
    s = bytes(buf).decode("latin-1")
    if kind == "OSC":
        num = s.split(";", 1)[0]
        if not digits(num):
            # Without a number before ';' the "number" can be stream text. Never print it.
            num = "(no number)"
        rest = s.split(";", 1)[1] if ";" in s else ""
        if rest.endswith("?") or rest == "?" or ";?" in s:
            t.queries["OSC %s;%s" % (num, "?" if rest == "?" else "...?")] += 1
        t.add("OSC %s (end %s)" % (num, term))
    elif kind == "DCS":
        head = ""
        for ch in s[:6]:
            if ch.isalpha() or ch in "+$=|>":
                head += ch
                if ch.isalpha():
                    break
            elif ch.isdigit() or ch == ";":
                head += ch
        t.add("DCS %s (end %s)" % (head, term))
        if head.startswith("+q") or head.startswith("$q"):
            t.queries["DCS %s" % head[:2]] += 1
    else:
        t.add("%s string (end %s)" % (kind, term))


def cp_name(cp):
    try:
        nm = unicodedata.name(chr(cp))
    except ValueError:
        nm = "?"
    w = unicodedata.east_asian_width(chr(cp))
    return "U+%04X %s (eaw %s)" % (cp, nm, w)


def report(name, t, out):
    out.append("== %s" % name)
    for k, v in sorted(t.c.items()):
        out.append("  %6d  %s" % (v, k))
    if t.queries:
        out.append("  queries that expect a reply:")
        for k, v in sorted(t.queries.items()):
            out.append("  %6d  %s" % (v, k))
    out.append("  largest CUP row %d, column %d" % (t.max_row, t.max_col))
    if t.stbm:
        out.append("  DECSTBM params: " + ", ".join("[%s] x%d" % kv for kv in sorted(t.stbm.items())))
    if t.cp:
        out.append("  non-ASCII code points:")
        for cp, v in sorted(t.cp.items()):
            out.append("  %6d  %s" % (v, cp_name(cp)))
    out.append("")


def main(argv):
    out = []
    total = Tally()
    for arg in argv[1:]:
        name, path = arg.split("=", 1)
        data = open(path, "rb").read()
        t = Tally()
        scan(data, t)
        report("%s (%d bytes)" % (name, len(data)), t, out)
        total.c.update(t.c)
        total.cp.update(t.cp)
        total.queries.update(t.queries)
        total.stbm.update(t.stbm)
        total.max_row = max(total.max_row, t.max_row)
        total.max_col = max(total.max_col, t.max_col)
    report("ALL", total, out)
    print("\n".join(out))


if __name__ == "__main__":
    main(sys.argv)

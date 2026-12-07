#!/usr/bin/python3 -I
"""audit.py: pre-publish audit of a git repository, all of its history.

Usage:
  tools/audit.py --repo DIR [--allow-email ADDR]... [--extra FILE] [--known FILE]
                 [--allow REGEX]... [--sysroot DIR] [--emit-known]

Scans every object reachable from every ref, every commit message and every author
and committer identity. For each finding it prints one line:

  FLAG <check>[/<kind>] <path>[:<line>] <commit, 12 characters> [HEAD]

It NEVER prints matched text. Exit status: 0 no finding, 1 any finding, 2 usage error.
Standard library only.

Checks: secret, email, private-path, extra, filetype, size, next-header, next-text,
cli-derived, raw-recording, scrub. The scrub check reads every version of the fixtures
test/fixtures/rec-*.in, mac-*.in and their .dump files: after the escape and control
sequences are removed, every run of 3 or more ASCII letters of an .in file must be a piece of
the a..z cycle; a .dump row may hold overwritten pieces, so its runs only need lower case;
non-ASCII text is allowed in the symbol ranges that tools/scrub.py keeps, and anywhere in
mac-vim-wide*.

  --extra FILE     one regex per line (case-insensitive). The file stays outside the
                   repository. The tool prints only the line number of the pattern.
  --known FILE     accepted findings. Lines: "COMMIT:PATH[:CHECK]" (COMMIT is a prefix of
                   7 or more hex digits, or *), "allow REGEX", "message-allow REGEX", or a
                   comment. A message-allow regex must match a whole line of a commit message
                   (and only there) for a text match on that line to be dropped. COMMIT:PATH
                   pairs hold SHAs and paths only, never text. PATH of an identity is
                   <identity>, of a commit message <message>, of a tag object <tag>.
  --allow REGEX    public text: a text match on a line that this regex matches is dropped.
  --allow-email    an e-mail address that is not a finding (the commit author).
  --sysroot DIR    a folder of NeXT headers; a blob with the same SHA-1 as one of its
                   files is a finding. Without the folder the check is skipped.
  --emit-known     print the findings as COMMIT:PATH:CHECK lines for a known file.

Images at app/NeXTerm.tiff and docs/*.png are printed as REVIEW (a human views each
one) and do not set the exit status. Every other image is a finding.
"""
import fnmatch
import hashlib
import os
import re
import subprocess
import sys

MAX_BLOB = 256 * 1024
SELF_PATH = "tools/audit.py"
CYCLE = "abcdefghijklmnopqrstuvwxyz"

# (check name, regex source, flags). Text checks run on blob content, commit messages,
# identities, tag objects and (for the first four tables) on path names.
SECRETS = [
    ("sk-ant", rb"sk-ant-"), ("oauth", rb"oauth"), ("refresh_token", rb"refresh_token"),
    ("access_token", rb"access_token"), ("bearer", rb"Bearer "), ("claude.ai", rb"claude\.ai/"),
    ("console.anthropic", rb"console\.anthropic"), ("private-key", rb"PRIVATE KEY"),
    ("ssh-rsa", rb"ssh-rsa"), ("ssh-ed25519", rb"ssh-ed25519"), ("api-key", rb"api[_-]?key"),
]
PRIVATE_PATHS = [
    ("/Users/", rb"/Users/"), ("/Volumes/", rb"/Volumes/"), ("/private/tmp", rb"/private/tmp"),
    ("/private/var", rb"/private/var"), ("claude-501", rb"claude-501"),
    ("scratchpad", rb"scratchpad"), (".claude/", rb"\.claude/"),
    ("nexterm-spike", rb"nexterm-spike"), ("nexterm-wt", rb"nexterm-wt"),
]
NEXT_TEXT = [
    ("NeXT Computer", rb"NeXT Computer, Inc\."), ("NeXT Software", rb"NeXT Software"),
    ("Apple Computer", rb"Apple Computer, Inc\."),
]
CLI_TEXT = [("@anthropic-ai", rb"@anthropic-ai"), ("Anthropic PBC", rb"Anthropic PBC")]
EMAIL = re.compile(rb"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")

# Path checks: glob patterns on the whole path or on any one path component.
CLI_PATHS = ["*.qbc", "claude.mjs", "cli.js"]
RAW_PATHS = ["test/fixtures/local/*", "*.raw", "*.raw.log", "*.raw.timing", "shots/*", "*/shots/*"]
ALLOWED_IMAGES = ["app/NeXTerm.tiff", "docs/*.png"]
IMAGE_KINDS = ("tiff", "png", "gif", "jpeg")

# scrub.py keeps these symbol ranges, so a scrubbed fixture can hold them.
KEEP = [
    (0x00A0, 0x00A0), (0x00B7, 0x00B7), (0x2022, 0x2022), (0x2026, 0x2026),
    (0x2190, 0x21FF), (0x2300, 0x23FF), (0x2500, 0x25FF), (0x2600, 0x27BF),
    (0x2800, 0x28FF), (0x2B00, 0x2BFF), (0xFFFD, 0xFFFD),
]
SCRUBBED = re.compile(r"^(rec|mac)-.+\.(in|dump)$")


def die(msg):
    sys.stderr.write("audit: " + msg + "\n")
    sys.exit(2)


class Repo:
    def __init__(self, path):
        self.path = path

    def git(self, *args, inp=None):
        r = subprocess.run(["git", "-C", self.path] + list(args), input=inp,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if r.returncode != 0:
            die("git %s failed: %s" % (args[0], r.stderr.decode("utf-8", "replace").strip()))
        return r.stdout

    def objects(self):
        """sha -> first path from rev-list; and the type of each sha."""
        paths = {}
        for line in self.git("rev-list", "--objects", "--all").decode("utf-8", "replace").splitlines():
            sha, _, path = line.partition(" ")
            paths.setdefault(sha, path)
        return paths

    def read_all(self, shas):
        """sha -> (type, bytes), through one cat-file process."""
        out = self.git("cat-file", "--batch", inp=("\n".join(shas) + "\n").encode())
        res, pos = {}, 0
        while pos < len(out):
            nl = out.index(b"\n", pos)
            sha, typ, size = out[pos:nl].decode().split()
            size = int(size)
            res[sha] = (typ, out[nl + 1:nl + 1 + size])
            pos = nl + 1 + size + 1
        return res

    def introductions(self):
        """blob sha -> [(commit, path)] for every commit that adds that blob at that path."""
        out = self.git("log", "--all", "--root", "-m", "-r", "--raw", "--no-abbrev",
                       "--no-renames", "--format=%x01%H").decode("utf-8", "replace")
        intro, commit = {}, None
        for line in out.splitlines():
            if line.startswith("\x01"):
                commit = line[1:]
            elif line.startswith(":"):
                meta, _, path = line.partition("\t")
                f = meta.split()
                if f[1] == "160000" or set(f[3]) == {"0"}:
                    continue
                pair = (commit, path)
                lst = intro.setdefault(f[3], [])
                if pair not in lst:
                    lst.append(pair)
        return intro

    def commits(self):
        """[(commit, identity text, message)] for every commit of every ref."""
        out = self.git("log", "--all", "--format=%H%x00%an <%ae>%n%cn <%ce>%x00%B%x00%x01").decode("utf-8", "replace")
        res = []
        for rec in out.split("\x01"):
            rec = rec.strip("\n")
            if rec.count("\x00") >= 2:
                h, ident, msg = rec.split("\x00")[:3]
                res.append((h, ident, msg))
        return res

    def head_blobs(self):
        res = set()
        r = subprocess.run(["git", "-C", self.path, "ls-tree", "-r", "HEAD"], stdout=subprocess.PIPE,
                           stderr=subprocess.PIPE)
        for line in r.stdout.decode("utf-8", "replace").splitlines():
            meta, _, path = line.partition("\t")
            res.add((path, meta.split()[2]))
        return res

    def refs(self):
        return self.git("for-each-ref", "--format=%(refname)").decode("utf-8", "replace").splitlines()


def sniff(data):
    h = data[:8]
    if h[:4] in (b"II*\x00", b"MM\x00*"):
        return "tiff"
    if h == b"\x89PNG\r\n\x1a\n":
        return "png"
    if h[:6] in (b"GIF87a", b"GIF89a"):
        return "gif"
    if h[:3] == b"\xff\xd8\xff":
        return "jpeg"
    if h[:4] in (b"\xfe\xed\xfa\xce", b"\xfe\xed\xfa\xcf", b"\xce\xfa\xed\xfe", b"\xcf\xfa\xed\xfe",
                 b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca"):
        return "macho"
    if h[:4] == b"\x7fELF":
        return "elf"
    if data[257:262] == b"ustar":
        return "tar"
    if h[:2] == b"\x1f\x8b":
        return "gzip"
    if h[:4] in (b"PK\x03\x04", b"PK\x05\x06"):
        return "zip"
    return None


def strip_sequences(data):
    """Remove escape and control sequences and control bytes; keep the text of strings."""
    out = bytearray()
    i, n = 0, len(data)
    while i < n:
        b = data[i]
        if b == 0x1B and i + 1 < n:
            c = data[i + 1]
            i += 2
            if c == 0x5B:                                   # CSI: up to the final byte
                while i < n and not 0x40 <= data[i] <= 0x7E:
                    i += 1
                i += 1
            elif c in (0x5D, 0x50, 0x58, 0x5E, 0x5F):       # OSC DCS SOS PM APC: keep the payload
                while i < n and data[i] not in (0x07, 0x1B):
                    out.append(data[i])
                    i += 1
                if i < n and data[i] == 0x1B and i + 1 < n and data[i + 1] == 0x5C:
                    i += 1
                i += 1
            elif 0x20 <= c <= 0x2F:                         # ESC intermediates final
                while i < n and 0x20 <= data[i] <= 0x2F:
                    i += 1
                i += 1
        elif b < 0x20 or b == 0x7F:
            i += 1
        else:
            out.append(b)
            i += 1
    return bytes(out)


def scrub_findings(base, data):
    """Kinds of finding for one scrubbed fixture version."""
    if base.endswith(".dump"):
        rows = []
        for line in data.split(b"\n"):
            if line.startswith(b"row ") and b"|" in line:
                rows.append(line[line.index(b"|") + 1:line.rindex(b"|")])
        text = b"\n".join(rows)
    else:
        text = strip_sequences(data)
    kinds = []
    for m in re.finditer(rb"[A-Za-z]{3,}", text):
        run = m.group(0).decode("ascii")
        # A dump holds text that the cursor moves overwrote, so its runs are cycle pieces in
        # any order: only a letter that is not lower case shows that the text is not scrubbed.
        if run.islower() if base.endswith(".dump") else run in CYCLE * (len(run) // 26 + 2):
            continue
        kinds.append("word")
        break
    wide = base.startswith("mac-vim-wide")
    for ch in text.decode("utf-8", "surrogateescape"):
        cp = ord(ch)
        if cp < 0x80 or 0xDC80 <= cp <= 0xDCFF:           # ASCII; an invalid byte that scrub.py keeps
            continue
        if wide or any(a <= cp <= b for a, b in KEEP):
            continue
        kinds.append("nonascii")
        break
    return kinds


class Audit:
    def __init__(self, a):
        self.a = a
        self.known = []       # (commit prefix or "*", path, check or None)
        self.allow = [re.compile(x.encode()) for x in a.allow]
        self.msg_allow = []
        self.extra = []
        self.allow_email = set(e.lower().encode() for e in a.allow_email)
        self.findings = []    # (check, path, line, commit)
        self.review = []
        self.load_files()
        self.text_checks = ([("secret/" + n, re.compile(p, re.I)) for n, p in SECRETS]
                            + [("private-path/" + n, re.compile(p)) for n, p in PRIVATE_PATHS]
                            + [("extra/#%d" % i, r) for i, r in self.extra]
                            + [("next-text/" + n, re.compile(p)) for n, p in NEXT_TEXT]
                            + [("cli-derived/" + n, re.compile(p)) for n, p in CLI_TEXT])
        self.path_checks = [c for c in self.text_checks if c[0].split("/")[0] in ("secret", "private-path", "extra")]

    def load_files(self):
        a = self.a
        if a.extra:
            if not os.path.isfile(a.extra):
                die("no extra file: " + a.extra)
            for i, line in enumerate(open(a.extra, encoding="utf-8").read().splitlines()):
                if line.strip() and not line.startswith("#"):
                    self.extra.append((i + 1, re.compile(line.strip().encode(), re.I)))
        if a.known:
            if not os.path.isfile(a.known):
                die("no known file: " + a.known)
            for line in open(a.known, encoding="utf-8").read().splitlines():
                line = line.strip()
                if not line or line.startswith("#"):
                    continue
                if line.startswith("message-allow "):
                    self.msg_allow.append(re.compile(line[14:].encode()))
                    continue
                if line.startswith("allow "):
                    self.allow.append(re.compile(line[6:].encode()))
                    continue
                f = line.split(":", 2)
                if len(f) < 2 or not (f[0] == "*" or re.fullmatch(r"[0-9a-f]{7,40}", f[0])):
                    die("bad known line: " + line)
                self.known.append((f[0], f[1], f[2] if len(f) > 2 else None))

    def accepted(self, check, path, commit):
        for c, p, k in self.known:
            if (c == "*" or commit.startswith(c)) and p == path and (k is None or check == k or check.startswith(k + "/")):
                return True
        return False

    def text_hits(self, data, message=False):
        """[(check, line number)] for content, skipping allowed lines and addresses."""
        hits = []
        for check, rx in self.text_checks:
            for m in rx.finditer(data):
                if self.line_allowed(data, m.start(), m.end(), message):
                    continue
                hits.append((check, data.count(b"\n", 0, m.start()) + 1))
                break
        for m in EMAIL.finditer(data):
            if m.group(0).lower() in self.allow_email or self.line_allowed(data, m.start(), m.end(), message):
                continue
            hits.append(("email", data.count(b"\n", 0, m.start()) + 1))
            break
        return hits

    def line_allowed(self, data, s, e, message=False):
        ls = data.rfind(b"\n", 0, s) + 1
        le = data.find(b"\n", e)
        line = data[ls:le if le >= 0 else len(data)]
        if message and any(r.fullmatch(line.rstrip(b"\r")) for r in self.msg_allow):
            return True
        return any(r.search(line) for r in self.allow)

    def path_hits(self, path):
        hits = []
        p = path.encode("utf-8", "surrogateescape")
        for check, rx in self.path_checks:
            if rx.search(p):
                hits.append((check + "@path", 0))
        parts = path.split("/")
        for pat in CLI_PATHS:
            if any(fnmatch.fnmatchcase(x, pat) for x in parts):
                hits.append(("cli-derived/" + pat, 0))
        for pat in RAW_PATHS:
            if fnmatch.fnmatchcase(path, pat):
                hits.append(("raw-recording/" + pat, 0))
        return hits

    def add(self, check, path, line, commit, head=False):
        self.findings.append((check, path, line, commit, head))

    def run(self):
        a = self.a
        repo = Repo(a.repo)
        names = repo.objects()
        intro = repo.introductions()
        objs = repo.read_all(list(names))
        head = repo.head_blobs()
        sysroot = set()
        if a.sysroot and os.path.isdir(a.sysroot):
            for root, _, files in os.walk(a.sysroot):
                for f in files:
                    try:
                        d = open(os.path.join(root, f), "rb").read()
                    except OSError:
                        continue
                    if len(d) >= 16:
                        sysroot.add(hashlib.sha1(b"blob %d\0" % len(d) + d).hexdigest())
        else:
            sys.stderr.write("audit: no sysroot folder, the NeXT header hash check is skipped\n")

        for sha, (typ, data) in sorted(objs.items()):
            if typ == "tag":
                for check, line in self.text_hits(data):
                    self.add(check, "<tag>", line, sha)
                continue
            if typ != "blob":
                continue
            pairs = intro.get(sha) or [("?", names[sha])]
            for commit, path in pairs:
                self.blob(sha, data, commit, path, sysroot, (path, sha) in head)

        for commit, ident, msg in repo.commits():
            for label, text in (("<identity>", ident), ("<message>", msg)):
                for check, line in self.text_hits(text.encode("utf-8", "surrogateescape"), label == "<message>"):
                    self.add(check, label, line, commit)
        for ref in repo.refs():
            for check, line in self.text_hits(ref.encode("utf-8", "surrogateescape")):
                self.add(check, "<ref>", line, "?")

    def blob(self, sha, data, commit, path, sysroot, at_head):
        for check, line in self.path_hits(path):
            self.add(check, path, line, commit, at_head)
        if path != SELF_PATH:
            for check, line in self.text_hits(data):
                self.add(check, path, line, commit, at_head)
        kind = sniff(data)
        if kind:
            if kind in IMAGE_KINDS and any(fnmatch.fnmatchcase(path, g) for g in ALLOWED_IMAGES):
                self.review.append((kind, path, commit, at_head))
            else:
                self.add("filetype/" + kind, path, 0, commit, at_head)
        if len(data) > MAX_BLOB:
            self.add("size", path, 0, commit, at_head)
        if sha in sysroot:
            self.add("next-header", path, 0, commit, at_head)
        base = path.rsplit("/", 1)[-1]
        if SCRUBBED.match(base):
            for k in scrub_findings(base, data):
                self.add("scrub/" + k, path, 0, commit, at_head)

    def report(self, emit_known):
        seen, bad, ok = set(), [], 0
        for f in sorted(self.findings, key=lambda x: (x[3], x[1], x[0], x[2])):
            check, path, line, commit, head = f
            if f in seen:
                continue
            seen.add(f)
            if self.accepted(check, path, commit):
                ok += 1
            else:
                bad.append(f)
        for check, path, line, commit, head in bad:
            if emit_known:
                print("%s:%s:%s" % (commit, path, check.split("@")[0]))
            else:
                print("FLAG %s %s%s %s%s" % (check, path, ":%d" % line if line else "", commit[:12],
                                      " HEAD" if head else ""))
        for kind, path, commit, _ in self.review:
            print("REVIEW image/%s %s %s" % (kind, path, commit[:12]))
        print("audit: %d finding(s), %d accepted by the known list, %d image(s) to review"
              % (len(bad), ok, len(self.review)))
        return 1 if bad else 0


def main():
    class A:
        repo, extra, known, sysroot, emit_known = ".", None, None, None, False
        allow, allow_email = [], []
    a = A()
    a.allow, a.allow_email = [], []
    args = sys.argv[1:]
    i = 0
    while i < len(args):
        o = args[i]
        if o == "--emit-known":
            a.emit_known = True
            i += 1
            continue
        if o not in ("--repo", "--extra", "--known", "--sysroot", "--allow", "--allow-email") or i + 1 >= len(args):
            sys.stderr.write(__doc__)
            sys.exit(2)
        v = args[i + 1]
        if o == "--allow":
            a.allow.append(v)
        elif o == "--allow-email":
            a.allow_email.append(v)
        else:
            setattr(a, o[2:], v)
        i += 2
    audit = Audit(a)
    audit.run()
    sys.exit(audit.report(a.emit_known))


main()

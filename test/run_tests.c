/*
 * run_tests.c: the NeXTerm core test runner (C89; the Mac and guest cc both build it).
 *
 * Usage:
 *   run_tests [-f DIR]            unit checks, then every fixture in DIR/MANIFEST
 *   run_tests [-f DIR] -d NAME    print the core's dump of fixture NAME
 *   run_tests [-f DIR] -u NAME    write DIR/NAME.dump from the core
 *   run_tests [-f DIR] -b NAME    print the byte stream of a .vt fixture (for refcheck)
 *   run_tests -p                  speed: feed 200 KB of text at 80x24 in 4 KB reads
 *
 * DIR defaults to test/fixtures. Output: one FAIL line per failure, then "PASS n FAIL m".
 *
 * Fixture kinds (NAME from MANIFEST):
 *   NAME.vt   hand fixture: text lines with C escapes, fed in order. The line ends in
 *             the file are not fed. Escapes: \e \r \n \t \b \a \\ \xHH \uXXXX \UXXXXXXXX.
 *             Lines that start with '#' are comments. Directives start with '%':
 *               %size COLS ROWS     (first line; default 80 24)
 *               %resize COLS ROWS
 *               %reply ESCAPED      the reply queue must hold exactly these bytes (drains it)
 *   NAME.in   raw bytes (a recording). NAME.cmds is optional: lines "size COLS ROWS",
 *             "feed N" (the next N bytes) and "resize COLS ROWS". Bytes left over are fed at the end.
 *   NAME.dump the expected nt_dump output.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "nt.h"
#include "tests.h"

/* The guest time.h has CLK_TCK (64) and no CLOCKS_PER_SEC. */
#ifndef CLOCKS_PER_SEC
#define CLOCKS_PER_SEC CLK_TCK
#endif

int npass, nfail;
static int nshown;
static const char *fixdir = "test/fixtures";

void fail(const char *name, const char *why, const char *a, const char *b)
{
    nfail++;
    if (nshown++ >= 60)
        return;
    printf("FAIL %s: %s", name, why);
    if (a)
        printf("\n  got:  %.110s", a);
    if (b)
        printf("\n  want: %.110s", b);
    printf("\n");
}

/* ------------------------------------------------------------ files */

static char *read_file(const char *path, long *len)
{
    FILE *f = fopen(path, "rb");
    char *buf;
    long n = 0, cap = 4096, r;

    if (!f)
        return 0;
    buf = (char *)malloc((size_t)cap + 1);
    while (buf) {
        if (n == cap) {
            char *nb;
            cap *= 2;
            nb = (char *)realloc(buf, (size_t)cap + 1);
            if (!nb) {
                free(buf);
                buf = 0;
                break;
            }
            buf = nb;
        }
        r = (long)fread(buf + n, 1, (size_t)(cap - n), f);
        if (r <= 0)
            break;
        n += r;
    }
    fclose(f);
    if (buf) {
        buf[n] = 0;
        if (len)
            *len = n;
    }
    return buf;
}

static char *path_of(const char *name, const char *ext)
{
    static char p[1024];

    sprintf(p, "%.400s/%.400s%s", fixdir, name, ext);
    return p;
}

char *dump_of(nt_term *t)
{
    int n = nt_dump(t, 0, 0);
    char *buf = (char *)malloc((size_t)n + 1);

    if (buf)
        nt_dump(t, buf, n + 1);
    return buf;
}

/* ------------------------------------------------------------ escapes */

static int hexdig(int c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

/* Decode C escapes of s[0..len) into out. Returns the byte count. */
static int unescape(const char *s, int len, char *out)
{
    int i = 0, n = 0, k, d, digits;
    unsigned int v;

    while (i < len) {
        if (s[i] != '\\' || i + 1 >= len) {
            out[n++] = s[i++];
            continue;
        }
        i++;
        switch (s[i]) {
        case 'e': case 'E': out[n++] = 0x1B; i++; break;
        case 'r': out[n++] = '\r'; i++; break;
        case 'n': out[n++] = '\n'; i++; break;
        case 't': out[n++] = '\t'; i++; break;
        case 'b': out[n++] = '\b'; i++; break;
        case 'a': out[n++] = 0x07; i++; break;
        case 'x': case 'u': case 'U':
            digits = s[i] == 'x' ? 2 : s[i] == 'u' ? 4 : 8;
            v = 0;
            i++;
            for (k = 0; k < digits && i < len && (d = hexdig((unsigned char)s[i])) >= 0; k++, i++)
                v = v * 16 + (unsigned int)d;
            if (digits == 2)
                out[n++] = (char)v;
            else
                n += nt_utf8_encode(v, out + n);
            break;
        default: out[n++] = s[i++]; break;
        }
    }
    return n;
}

/* ------------------------------------------------------------ fixtures */

/* Run fixture NAME. Returns a terminal (caller frees) or 0. *bytes gets the fed stream if asked. */
static nt_term *run_fixture(const char *name, int quiet, char **stream, long *nstream)
{
    long len = 0, clen = 0, off = 0, k;
    char *data, *cmds, *line, *next, *tmp;
    nt_term *t = 0;
    int cols = 80, rows = 24, a, b, n;
    char rbuf[4096];
    long sn = 0;

    data = read_file(path_of(name, ".vt"), &len);
    if (data) {
        /* Decoded text is never longer than its source; a resize marker (at most
           24 bytes) replaces a directive line of at least 12 bytes. */
        tmp = (char *)malloc((size_t)len * 2 + 64);
        if (stream)
            *stream = (char *)malloc((size_t)len * 2 + 64);
        for (line = data; line && *line; line = next) {
            next = strchr(line, '\n');
            n = next ? (int)(next - line) : (int)strlen(line);
            if (next)
                next++;
            if (n > 0 && line[n - 1] == '\r')
                n--;
            if (n == 0 || line[0] == '#')
                continue;
            if (line[0] == '%') {
                if (sscanf(line, "%%size %d %d", &a, &b) == 2) {
                    cols = a;
                    rows = b;
                } else if (sscanf(line, "%%resize %d %d", &a, &b) == 2) {
                    if (!t)
                        t = nt_new(cols, rows);
                    if (stream && *stream) {
                        /* refcheck marker: ESC ] 9999 ; resize COLS ROWS BEL is not fed. */
                        sprintf(rbuf, "\033]9999;%d;%d\007", a, b);
                        memcpy(*stream + sn, rbuf, strlen(rbuf));
                        sn += (long)strlen(rbuf);
                    }
                    if (t && nt_resize(t, a, b) < 0 && !quiet)
                        fail(name, "resize failed", 0, 0);
                } else if (strncmp(line, "%reply", 6) == 0 && (n == 6 || line[6] == ' ')) {
                    int want = n > 7 ? unescape(line + 7, n - 7, tmp) : 0, got;
                    if (!t)
                        t = nt_new(cols, rows);
                    got = nt_reply(t, rbuf, (int)sizeof(rbuf));
                    if (!quiet) {
                        if (got == want && memcmp(rbuf, tmp, (size_t)got) == 0) {
                            npass++;
                        } else {
                            char g[200], w[200];
                            int i, gi = 0, wi = 0;
                            for (i = 0; i < got && gi < 190; i++)
                                gi += sprintf(g + gi, (rbuf[i] >= 32 && rbuf[i] < 127) ? "%c" : "\\x%02x",
                                              (unsigned char)rbuf[i]);
                            g[gi] = 0;
                            for (i = 0; i < want && wi < 190; i++)
                                wi += sprintf(w + wi, (tmp[i] >= 32 && tmp[i] < 127) ? "%c" : "\\x%02x",
                                              (unsigned char)tmp[i]);
                            w[wi] = 0;
                            fail(name, "reply", g, w);
                        }
                    }
                }
                continue;
            }
            if (!t)
                t = nt_new(cols, rows);
            n = unescape(line, n, tmp);
            if (stream && *stream) {
                memcpy(*stream + sn, tmp, (size_t)n);
                sn += n;
            }
            nt_feed(t, tmp, n);
        }
        if (!t)
            t = nt_new(cols, rows);
        if (nstream)
            *nstream = sn;
        free(tmp);
        free(data);
        return t;
    }
    data = read_file(path_of(name, ".in"), &len);
    if (!data) {
        if (!quiet)
            fail(name, "no .vt or .in file", 0, 0);
        return 0;
    }
    cmds = read_file(path_of(name, ".cmds"), &clen);
    if (cmds && sscanf(cmds, "size %d %d", &a, &b) == 2) {
        cols = a;
        rows = b;
    }
    t = nt_new(cols, rows);
    for (line = cmds; t && line && *line; line = next) {
        next = strchr(line, '\n');
        if (next)
            next++;
        if (sscanf(line, "feed %ld", &k) == 1) {
            if (k > len - off)
                k = len - off;
            nt_feed(t, data + off, (int)k);
            off += k;
        } else if (sscanf(line, "resize %d %d", &a, &b) == 2) {
            nt_resize(t, a, b);
        }
    }
    if (t && off < len)
        nt_feed(t, data + off, (int)(len - off));
    if (t)
        while (nt_reply(t, rbuf, (int)sizeof(rbuf)) > 0)
            ;
    free(cmds);
    free(data);
    return t;
}

static void check_fixture(const char *name)
{
    nt_term *t = run_fixture(name, 0, 0, 0);
    char *got, *want, *g, *w, *ge, *we;
    int line = 1;
    char why[64];

    if (!t)
        return;
    got = dump_of(t);
    want = read_file(path_of(name, ".dump"), 0);
    if (!want) {
        fail(name, "no .dump file", 0, 0);
    } else if (strcmp(got, want) == 0) {
        npass++;
    } else {
        g = got;
        w = want;
        for (;;) {
            ge = strchr(g, '\n');
            we = strchr(w, '\n');
            if (!ge || !we || ge - g != we - w || memcmp(g, w, (size_t)(ge - g)) != 0)
                break;
            g = ge + 1;
            w = we + 1;
            line++;
        }
        if (ge)
            *ge = 0;
        if (we)
            *we = 0;
        sprintf(why, "dump differs at line %d", line);
        fail(name, why, g, w);
    }
    free(got);
    free(want);
    nt_free(t);
}

/* ------------------------------------------------------------ unit checks */

void feed(nt_term *t, const char *s)
{
    nt_feed(t, s, (int)strlen(s));
}

static int reply_is(nt_term *t, const char *want)
{
    char buf[512];
    int n = nt_reply(t, buf, (int)sizeof(buf));

    return n == (int)strlen(want) && memcmp(buf, want, (size_t)n) == 0;
}

static int key_is(nt_term *t, int key, unsigned int ch, int mods, const char *want)
{
    char buf[32];
    int n = nt_key(t, key, ch, mods, buf, (int)sizeof(buf));

    return n == (int)strlen(want) && memcmp(buf, want, (size_t)n) == 0;
}

static int nskey_is(nt_term *t, unsigned int c, unsigned int c0, unsigned int flags, int meta,
                    const char *want, int wlen)
{
    unsigned short a[1], b[1];
    char buf[32];
    int n;

    a[0] = (unsigned short)c;
    b[0] = (unsigned short)c0;
    n = nt_key_openstep(t, a, 1, b, 1, flags, meta, buf, (int)sizeof(buf));
    return n == wlen && memcmp(buf, want, (size_t)n) == 0;
}

static void unit_text(void)
{
    nt_term *t = nt_new(10, 3);
    char u[4];
    int i, ok;

    feed(t, "\xc3\xa9\xbd" "A\xe2\x94" "B\xc0\x80" "C");
    CHECK("utf8 e-acute", nt_row(t, 0)[0].ch == 0xE9);
    CHECK("utf8 lone continuation", nt_row(t, 0)[1].ch == 0xFFFD);
    CHECK("utf8 A", nt_row(t, 0)[2].ch == 'A');
    CHECK("utf8 cut sequence", nt_row(t, 0)[3].ch == 0xFFFD && nt_row(t, 0)[4].ch == 'B');
    CHECK("utf8 overlong", nt_row(t, 0)[5].ch == 0xFFFD && nt_row(t, 0)[6].ch == 'C');
    nt_free(t);
    t = nt_new(10, 3);
    {
        const char *s = "\xe2\x94\x80\xf0\x9f\x98\x80";
        for (i = 0; s[i]; i++)
            nt_feed(t, s + i, 1);
    }
    CHECK("utf8 split feed", nt_row(t, 0)[0].ch == 0x2500 && nt_row(t, 0)[1].ch == 0x1F600 &&
                             nt_row(t, 0)[1].width == 2 && nt_row(t, 0)[2].width == 0);
    nt_free(t);
    CHECK("width A", nt_wcwidth('A') == 1);
    CHECK("width CJK", nt_wcwidth(0x4E00) == 2);
    CHECK("width emoji", nt_wcwidth(0x1F600) == 2);
    CHECK("width combining", nt_wcwidth(0x0301) == 0);
    CHECK("width ZWSP", nt_wcwidth(0x200B) == 0);
    CHECK("width box", nt_wcwidth(0x2500) == 1);
    CHECK("width prompt 276F", nt_wcwidth(0x276F) == 1);
    CHECK("width spinner 2733", nt_wcwidth(0x2733) == 1);
    CHECK("width fullwidth A", nt_wcwidth(0xFF21) == 2);
    CHECK("width watch emoji 231A", nt_wcwidth(0x231A) == 2);
    CHECK("width control", nt_wcwidth(0x1B) == -1 && nt_wcwidth(0x85) == -1);
    CHECK("utf8 encode", nt_utf8_encode(0x41, u) == 1 && nt_utf8_encode(0xE9, u) == 2 &&
                         nt_utf8_encode(0x2500, u) == 3 && nt_utf8_encode(0x1F600, u) == 4 &&
                         (unsigned char)u[0] == 0xF0);
    CHECK("nextstep from 81", nt_from_nextstep(0x81) == 0xC0);
    CHECK("nextstep from D0", nt_from_nextstep(0xD0) == 0x2014);
    CHECK("nextstep from AE", nt_from_nextstep(0xAE) == 0xFB01);
    CHECK("nextstep from FE unused", nt_from_nextstep(0xFE) == 0);
    CHECK("nextstep to", nt_to_nextstep(0xC0) == 0x81 && nt_to_nextstep(0x2014) == 0xD0 &&
                         nt_to_nextstep('A') == 'A' && nt_to_nextstep(0x2500) == -1);
    ok = 1;
    for (i = 0x80; i <= 0xFD; i++)
        if (nt_to_nextstep(nt_from_nextstep((unsigned char)i)) != i)
            ok = 0;
    CHECK("nextstep round trip 80-FD", ok);
}

static void unit_replies(void)
{
    nt_term *t = nt_new(80, 24);

    feed(t, "\033[c");
    CHECK("DA1", reply_is(t, "\033[?62;22c"));
    feed(t, "\033[>c");
    CHECK("DA2", reply_is(t, "\033[>0;95;0c"));
    feed(t, "\033[>0q");
    CHECK("XTVERSION", reply_is(t, "\033P>|NeXTerm(" NT_VERSION ")\033\\"));
    feed(t, "\033[5n");
    CHECK("DSR 5", reply_is(t, "\033[0n"));
    feed(t, "\033[3;7H\033[6n");
    CHECK("CPR", reply_is(t, "\033[3;7R"));
    feed(t, "\033[?6n");
    CHECK("DECXCPR", reply_is(t, "\033[?3;7;1R"));
    feed(t, "\033[5;10r\033[?6h\033[2;3H\033[6n\033[?6l\033[r");
    CHECK("CPR origin mode", reply_is(t, "\033[2;3R"));
    feed(t, "\033[?2026$p");
    CHECK("DECRQM 2026 reset", reply_is(t, "\033[?2026;2$y"));
    feed(t, "\033[?2026h\033[?2026$p");
    CHECK("DECRQM 2026 set", reply_is(t, "\033[?2026;1$y") && nt_mode(t, NT_MODE_SYNC));
    feed(t, "\033[?2026l\033[?9999$p");
    CHECK("DECRQM unknown", reply_is(t, "\033[?9999;0$y"));
    feed(t, "\033]10;?\007");
    CHECK("OSC 10 BEL", reply_is(t, "\033]10;rgb:e5e5/e5e5/e5e5\007"));
    feed(t, "\033]11;?\033\\");
    CHECK("OSC 11 ST", reply_is(t, "\033]11;rgb:0000/0000/0000\033\\"));
    feed(t, "\033]10;?;?\007");
    CHECK("OSC 10 and 11", reply_is(t, "\033]10;rgb:e5e5/e5e5/e5e5\007\033]11;rgb:0000/0000/0000\007"));
    feed(t, "\033]4;1;?\007");
    CHECK("OSC 4 query", reply_is(t, "\033]4;1;rgb:cdcd/0000/0000\007"));
    feed(t, "\033]4;1;rgb:12/34/56\007\033]4;1;?\007");
    CHECK("OSC 4 set", reply_is(t, "\033]4;1;rgb:1212/3434/5656\007") &&
                       nt_rgb(t, NT_COLOR_INDEX(1), 1) == 0x123456);
    feed(t, "\033]104\007");
    CHECK("OSC 104", nt_rgb(t, NT_COLOR_INDEX(1), 1) == 0xCD0000);
    feed(t, "\033]11;#102030\007");
    CHECK("OSC 11 set", nt_rgb(t, NT_COLOR_DEFAULT, 0) == 0x102030 &&
                        (nt_take_events(t) & NT_EV_COLORS));
    feed(t, "\033]111\007");
    CHECK("OSC 111", nt_rgb(t, NT_COLOR_DEFAULT, 0) == 0);
    nt_focus(t, 1);
    CHECK("focus off", nt_reply_pending(t) == 0);
    feed(t, "\033[?1004h");
    nt_focus(t, 1);
    nt_focus(t, 0);
    CHECK("focus on", reply_is(t, "\033[I\033[O"));
    feed(t, "\033[18t");
    CHECK("XTWINOPS 18", reply_is(t, "\033[8;24;80t"));
    feed(t, "\033[?4m\033[>4;2m\033[0%m\033P+q544e\033\\\033[<u\033[?u");
    CHECK("ignored queries", nt_reply_pending(t) == 0);
    CHECK("rgb truecolor", nt_rgb(t, NT_COLOR_RGB(1, 2, 3), 1) == 0x010203);
    CHECK("rgb cube", nt_rgb(t, NT_COLOR_INDEX(196), 1) == 0xFF0000);
    CHECK("rgb grey", nt_rgb(t, NT_COLOR_INDEX(232), 1) == 0x080808);
    feed(t, "\033]0;hello\007");
    CHECK("title", strcmp(nt_title(t), "hello") == 0 && (nt_take_events(t) & NT_EV_TITLE));
    feed(t, "\033]9;done\033\\\a");
    CHECK("notify and bell", strcmp(nt_notify_text(t), "done") == 0 &&
                             nt_take_events(t) == (NT_EV_NOTIFY | NT_EV_BELL));
    /* Invalid UTF-8 in OSC text becomes U+FFFD, as on the screen (lone byte, cut, overlong). */
    feed(t, "\033]0;a\377b\303(\300\257c\342\224\200\007");
    CHECK("title invalid utf8", strcmp(nt_title(t), "a\357\277\275b\357\277\275(\357\277\275c\342\224\200") == 0);
    feed(t, "\033]9;\200x\360\237\230\033\\");
    CHECK("notify invalid utf8", strcmp(nt_notify_text(t), "\357\277\275x\357\277\275") == 0);
    {
        char osc[220];
        const char *tt;
        int i, ok;

        memcpy(osc, "\033]2;", 4);
        memset(osc + 4, 0xFF, 200);
        osc[204] = 7;
        nt_feed(t, osc, 205);
        tt = nt_title(t);
        ok = strlen(tt) == 255;
        for (i = 0; ok && i < 255; i += 3)
            ok = memcmp(tt + i, "\357\277\275", 3) == 0;
        CHECK("title U+FFFD run fits", ok);
    }
    nt_free(t);
}

static void unit_keys(void)
{
    nt_term *t = nt_new(80, 24);
    char buf[4];

    CHECK("key up", key_is(t, NT_KEY_UP, 0, 0, "\033[A"));
    CHECK("key shift-up", key_is(t, NT_KEY_UP, 0, NT_MOD_SHIFT, "\033[1;2A"));
    CHECK("key ctrl-left", key_is(t, NT_KEY_LEFT, 0, NT_MOD_CTRL, "\033[1;5D"));
    CHECK("key meta-right", key_is(t, NT_KEY_RIGHT, 0, NT_MOD_META, "\033[1;3C"));
    CHECK("key home", key_is(t, NT_KEY_HOME, 0, 0, "\033[H"));
    CHECK("key end", key_is(t, NT_KEY_END, 0, 0, "\033[F"));
    CHECK("key pgup", key_is(t, NT_KEY_PGUP, 0, 0, "\033[5~"));
    CHECK("key shift-pgdn", key_is(t, NT_KEY_PGDN, 0, NT_MOD_SHIFT, "\033[6;2~"));
    CHECK("key delete", key_is(t, NT_KEY_DELETE, 0, 0, "\033[3~"));
    CHECK("key F1", key_is(t, NT_KEY_F1, 0, 0, "\033OP"));
    CHECK("key F5", key_is(t, NT_KEY_F1 + 4, 0, 0, "\033[15~"));
    CHECK("key F12", key_is(t, NT_KEY_F1 + 11, 0, 0, "\033[24~"));
    CHECK("key ctrl-F3", key_is(t, NT_KEY_F1 + 2, 0, NT_MOD_CTRL, "\033[1;5R"));
    CHECK("key backspace", key_is(t, NT_KEY_BACKSPACE, 0, 0, "\177"));
    CHECK("key backtab", key_is(t, NT_KEY_BACKTAB, 0, 0, "\033[Z"));
    CHECK("key return", key_is(t, NT_KEY_RETURN, 0, 0, "\r"));
    CHECK("key ctrl-a", key_is(t, NT_KEY_CHAR, 'a', NT_MOD_CTRL, "\001"));
    CHECK("key meta-x", key_is(t, NT_KEY_CHAR, 'x', NT_MOD_META, "\033x"));
    CHECK("key utf8", key_is(t, NT_KEY_CHAR, 0xE9, 0, "\xc3\xa9"));
    CHECK("key small buffer", nt_key(t, NT_KEY_F1 + 4, 0, 0, buf, 4) == 0);
    CHECK("key exact buffer", nt_key(t, NT_KEY_F1, 0, 0, buf, 3) == 3 && memcmp(buf, "\033OP", 3) == 0);
    feed(t, "\033[?1h\033=");
    CHECK("key app up", key_is(t, NT_KEY_UP, 0, 0, "\033OA"));
    CHECK("key app home", key_is(t, NT_KEY_HOME, 0, 0, "\033OH"));
    CHECK("key app shift-up", key_is(t, NT_KEY_UP, 0, NT_MOD_SHIFT, "\033[1;2A"));
    CHECK("key app kp enter", key_is(t, NT_KEY_KP_ENTER, 0, 0, "\033OM"));
    /* OPENSTEP events from test/KEYS.txt */
    CHECK("ns app arrow", nskey_is(t, 0xF700, 0xF700, NT_NS_NUMPAD | NT_NS_FUNC, 0, "\033OA", 3));
    CHECK("ns kp enter app", nskey_is(t, 0x03, 0x03, NT_NS_NUMPAD, 0, "\033OM", 3));
    CHECK("ns kp 1 app", nskey_is(t, '1', '1', NT_NS_NUMPAD, 0, "\033Oq", 3));
    feed(t, "\033[?1l\033>");
    CHECK("ns up", nskey_is(t, 0xF700, 0xF700, NT_NS_NUMPAD | NT_NS_FUNC, 0, "\033[A", 3));
    CHECK("ns shift-up", nskey_is(t, 0xF700, 0xF700, NT_NS_SHIFT | NT_NS_NUMPAD | NT_NS_FUNC, 0,
                                  "\033[1;2A", 6));
    CHECK("ns home", nskey_is(t, 0xF729, 0xF729, NT_NS_FUNC, 0, "\033[H", 3));
    CHECK("ns pgup", nskey_is(t, 0xF72C, 0xF72C, NT_NS_FUNC, 0, "\033[5~", 4));
    CHECK("ns delete", nskey_is(t, 0xF728, 0xF728, NT_NS_FUNC, 0, "\033[3~", 4));
    CHECK("ns F2", nskey_is(t, 0xF705, 0xF705, NT_NS_FUNC, 0, "\033OQ", 3));
    CHECK("ns F12", nskey_is(t, 0xF70F, 0xF70F, NT_NS_FUNC, 0, "\033[24~", 5));
    CHECK("ns kp enter", nskey_is(t, 0x03, 0x03, NT_NS_NUMPAD, 0, "\r", 1));
    CHECK("ns kp 1", nskey_is(t, '1', '1', NT_NS_NUMPAD, 0, "1", 1));
    CHECK("ns ctrl-c", nskey_is(t, 0x03, 'c', NT_NS_CONTROL, 0, "\003", 1));
    CHECK("ns ctrl-a", nskey_is(t, 0x01, 'a', NT_NS_CONTROL, 0, "\001", 1));
    CHECK("ns ctrl-space", nskey_is(t, 0x00, ' ', NT_NS_CONTROL, 0, "\000", 1));
    CHECK("ns ctrl-[", nskey_is(t, 0x1B, '[', NT_NS_CONTROL, 0, "\033", 1));
    CHECK("ns ctrl-2", nskey_is(t, '2', '2', NT_NS_CONTROL, 0, "\000", 1));
    CHECK("ns ctrl-6", nskey_is(t, '6', '6', NT_NS_CONTROL, 0, "\036", 1));
    CHECK("ns ctrl-/", nskey_is(t, '/', '/', NT_NS_CONTROL, 0, "\037", 1));
    CHECK("ns ctrl-minus", nskey_is(t, 0x1F, '-', NT_NS_CONTROL, 0, "\037", 1));
    CHECK("ns shift-tab", nskey_is(t, 0x19, 0x19, NT_NS_SHIFT, 0, "\033[Z", 3));
    CHECK("ns ctrl-y", nskey_is(t, 0x19, 'y', NT_NS_CONTROL, 0, "\031", 1));
    CHECK("ns backspace", nskey_is(t, 0x7F, 0x7F, 0, 0, "\177", 1));
    CHECK("ns return", nskey_is(t, 0x0D, 0x0D, 0, 0, "\r", 1));
    CHECK("ns escape", nskey_is(t, 0x1B, 0x1B, 0, 0, "\033", 1));
    CHECK("ns shift-a", nskey_is(t, 'A', 'A', NT_NS_SHIFT | (1U << 16), 0, "A", 1));
    CHECK("ns alt-f meta", nskey_is(t, 0x192, 'f', NT_NS_ALT, 1, "\033f", 2));
    CHECK("ns alt-shift-f meta", nskey_is(t, 0x192, 'f', NT_NS_ALT | NT_NS_SHIFT, 1, "\033F", 2));
    CHECK("ns alt-f text", nskey_is(t, 0x192, 'f', NT_NS_ALT, 0, "\xc6\x92", 2));
    CHECK("ns alt-backspace meta", nskey_is(t, 0x7F, 0x7F, NT_NS_ALT, 1, "\033\177", 2));
    CHECK("ns command", nskey_is(t, 'f', 'f', NT_NS_COMMAND, 0, "", 0));
    CHECK("ns ctrl-up", nskey_is(t, 0xF700, 0xF700, NT_NS_CONTROL | NT_NS_NUMPAD | NT_NS_FUNC, 0,
                                 "\033[1;5A", 6));
    feed(t, "\033[20h");
    CHECK("key return LNM", key_is(t, NT_KEY_RETURN, 0, 0, "\r\n"));
    nt_free(t);
}

static int count_dirty(nt_term *t)
{
    int y, n = 0;

    for (y = 0; y < nt_rows(t); y++)
        n += nt_dirty(t, y) ? 1 : 0;
    return n;
}

static void unit_damage(void)
{
    nt_term *t = nt_new(10, 6);
    int top = -1, bot = -1, n;

    CHECK("new all dirty", count_dirty(t) == 6);
    nt_clear_dirty(t);
    CHECK("clear", count_dirty(t) == 0 && nt_take_scroll(t, 0, 0) == 0);
    feed(t, "\033[6;1H");
    CHECK("cursor move dirties old and new row", count_dirty(t) == 2 && nt_dirty(t, 0) && nt_dirty(t, 5));
    nt_clear_dirty(t);
    feed(t, "\n");
    n = nt_take_scroll(t, &top, &bot);
    CHECK("scroll up 1", n == 1 && top == 0 && bot == 5);
    CHECK("scroll dirty rows", nt_dirty(t, 5) && nt_dirty(t, 4) && !nt_dirty(t, 0) && !nt_dirty(t, 3));
    nt_clear_dirty(t);
    feed(t, "\033[2;5r\033[5;1H\n\n");
    n = nt_take_scroll(t, &top, &bot);
    CHECK("region scroll 2", n == 2 && top == 1 && bot == 4);
    nt_clear_dirty(t);
    feed(t, "\033[2;1H\033M\033[5;1H\n");
    n = nt_take_scroll(t, &top, &bot);
    CHECK("down then up nets 0", n == 0);
    nt_clear_dirty(t);
    feed(t, "\033[5;1H\n\033[r\033[6;1H\n");
    n = nt_take_scroll(t, &top, &bot);
    CHECK("mixed regions: no copy, all dirty", n == 0 && count_dirty(t) == 6);
    nt_clear_dirty(t);
    feed(t, "\033[6;1H\n\n\n\n\n\n\n");
    CHECK("scroll of a full screen: no copy, all dirty", nt_take_scroll(t, 0, 0) == 0 && count_dirty(t) == 6);
    nt_clear_dirty(t);
    feed(t, "\033[3;1Hx\033[6;1H\n");
    n = nt_take_scroll(t, &top, &bot);
    CHECK("dirty row moves with content", n == 1 && nt_dirty(t, 1) && !nt_dirty(t, 2));
    nt_clear_dirty(t);
    feed(t, "\033[?1049h");
    CHECK("alt screen all dirty", count_dirty(t) == 6 && nt_take_scroll(t, 0, 0) == 0);
    nt_clear_dirty(t);
    feed(t, "\033[?25l");
    CHECK("hide cursor dirties its row", count_dirty(t) == 1);
    nt_free(t);
}

/*
 * Damage model: a fake front end that copies pixels as nt_take_scroll says and
 * draws only dirty rows, with the cursor drawn on the row it is on. After every
 * frame its picture (cells plus the drawn cursor) must equal the core screen.
 */
#define MW 40
#define MH 12
static nt_cell mcell[MH][MW];
static unsigned char mcur[MH][MW];
static unsigned int lcg = 1;

static unsigned int rnd(unsigned int n)
{
    lcg = lcg * 1103515245U + 12345U;
    return ((lcg >> 8) & 0xFFFFFU) % n;
}

static int model_frame(nt_term *t)
{
    int top = 0, bot = 0, n, y, x, cx, cy, vis, cols = nt_cols(t), rows = nt_rows(t);
    const nt_cell *r;

    n = nt_take_scroll(t, &top, &bot);
    if (n > 0) {
        for (y = top; y + n <= bot; y++) {
            memcpy(mcell[y], mcell[y + n], sizeof(mcell[0]));
            memcpy(mcur[y], mcur[y + n], sizeof(mcur[0]));
        }
    } else if (n < 0) {
        for (y = bot; y + n >= top; y--) {
            memcpy(mcell[y], mcell[y + n], sizeof(mcell[0]));
            memcpy(mcur[y], mcur[y + n], sizeof(mcur[0]));
        }
    }
    vis = nt_cursor(t, &cx, &cy);
    for (y = 0; y < rows; y++) {
        if (!nt_dirty(t, y))
            continue;
        memcpy(mcell[y], nt_row(t, y), (size_t)cols * sizeof(nt_cell));
        memset(mcur[y], 0, sizeof(mcur[0]));
        if (vis && y == cy)
            mcur[y][cx] = 1;
    }
    nt_clear_dirty(t);
    for (y = 0; y < rows; y++) {
        r = nt_row(t, y);
        for (x = 0; x < cols; x++) {
            if (memcmp(&mcell[y][x], &r[x], sizeof(nt_cell)) != 0)
                return 0;
            if (mcur[y][x] != (vis && y == cy && x == cx))
                return 0;
        }
    }
    return 1;
}

static void unit_damage_model(void)
{
    static const char *pool[] = {
        "abc", "xyzzy", "\xe4\xb8\x80", "\r\n", "\n", "\r", "\033M", "\033D", "\033[S", "\033[2T",
        "\033[L", "\033[2M", "\033[J", "\033[1K", "\033[3@", "\033[2P", "\033[?25l", "\033[?25h",
        "\033[?1049h", "\033[?1049l", "\033[r", "\033[A", "\033[5B", "\033[3C", "\033[2 q", "\t",
        "\033[31mred\033[m", "\033[H", "\033[10;1H", "\033[12;40H", "\033[3;9r", "\033[2;5r"
    };
    char seq[32];
    int run, f, k, ok, bad_frame;
    nt_term *t;

    for (run = 0; run < 20; run++) {
        lcg = (unsigned int)run * 7919U + 1U;
        t = nt_new(MW, MH);
        memset(mcell, 0, sizeof(mcell));
        memset(mcur, 0, sizeof(mcur));
        ok = model_frame(t);
        bad_frame = ok ? -1 : 0;
        for (f = 1; f <= 300 && ok; f++) {
            for (k = (int)rnd(6) + 1; k > 0; k--) {
                unsigned int i = rnd(sizeof(pool) / sizeof(pool[0]));
                if (pool[i][0] == '\033' && pool[i][1] == '[' && pool[i][2] == '1' && pool[i][3] == '0') {
                    sprintf(seq, "\033[%u;%uH", rnd(MH) + 1, rnd(MW) + 1);
                    feed(t, seq);
                } else {
                    feed(t, pool[i]);
                }
            }
            ok = model_frame(t);
            if (!ok)
                bad_frame = f;
        }
        if (ok) {
            npass++;
        } else {
            char why[80];
            sprintf(why, "damage model differs (run %d, frame %d)", run, bad_frame);
            fail("damage model", why, 0, 0);
        }
        nt_free(t);
    }
}

/* Random bytes (biased to escape syntax) with resizes, keys and dumps: must not crash (ASan run). */
static void unit_garbage(void)
{
    static const char alpha[] = "\033\033\033[[[]]P;;;:?>$ !?\"0123456789mHJKLMPr@hlqtcnbAEST\007\030\r\n\b\t"
                                "\xe4\xb8\x80\x9c\xbd\xf0\x9fx";
    char buf[512], out[64];
    int run, i, k, n, ok = 1;
    nt_term *t;
    unsigned short ch[2];
    char *d;

    lcg = 4242;
    t = nt_new(80, 24);
    for (run = 0; run < 2000 && t; run++) {
        n = (int)rnd(sizeof(buf));
        for (i = 0; i < n; i++)
            buf[i] = rnd(4) ? alpha[rnd(sizeof(alpha) - 1)] : (char)rnd(256);
        nt_feed(t, buf, n);
        while (nt_reply(t, out, (int)sizeof(out)) > 0)
            ;
        if (rnd(10) == 0)
            nt_resize(t, (int)rnd(100) + 1, (int)rnd(40) + 1);
        if (rnd(20) == 0)
            nt_set_history(t, (int)rnd(50));
        for (k = 0; k < 3; k++) {
            ch[0] = (unsigned short)(rnd(3) ? 0xF700 + rnd(0x40) : rnd(0x80));
            ch[1] = (unsigned short)rnd(0x10000);
            nt_key_openstep(t, ch, 1, ch + 1, 1, rnd(0x1000000), (int)rnd(2), out, (int)rnd(sizeof(out)));
        }
        if (rnd(25) == 0) {
            d = dump_of(t);
            if (!d || strncmp(d, "size ", 5) != 0)
                ok = 0;
            free(d);
        }
        if (nt_history_count(t) > 0 && !nt_history_row(t, nt_history_count(t) - 1, 0))
            ok = 0;
        nt_take_scroll(t, 0, 0);
        for (i = 0; i < nt_rows(t); i++)
            nt_dirty(t, i);
        nt_clear_dirty(t);
    }
    CHECK("garbage stream survives", t != 0 && ok);
    nt_free(t);
}

static void unit_resize(void)
{
    nt_term *t = nt_new(10, 4);
    const nt_cell *r;
    int n, x, y;
    char buf[8];

    feed(t, "a\r\nb\r\nc\r\nd");
    CHECK("resize ok", nt_resize(t, 10, 2) == 0);
    CHECK("shrink keeps cursor line", nt_row(t, 0)[0].ch == 'c' && nt_row(t, 1)[0].ch == 'd' &&
                                      nt_history_count(t) == 2);
    nt_cursor(t, &x, &y);
    CHECK("shrink cursor", x == 1 && y == 1);
    r = nt_history_row(t, 0, &n);
    CHECK("history oldest", r && r[0].ch == 'a' && n == 10);
    nt_resize(t, 10, 4);
    CHECK("grow pulls history back", nt_row(t, 0)[0].ch == 'a' && nt_row(t, 3)[0].ch == 'd' &&
                                     nt_history_count(t) == 0);
    nt_cursor(t, &x, &y);
    CHECK("grow cursor", x == 1 && y == 3);
    feed(t, "\033[H\033[2J\033[1;9H\xe4\xb8\x80");
    nt_resize(t, 9, 4);
    CHECK("cut wide char", nt_row(t, 0)[8].ch == 0);
    nt_resize(t, 3, 2);
    nt_resize(t, 30, 8);
    CHECK("tiny then big", nt_cols(t) == 30 && nt_rows(t) == 8);
    nt_free(t);
    t = nt_new(4, 2);
    nt_set_history(t, 3);
    feed(t, "1\r\n2\r\n3\r\n4\r\n5\r\n6");
    CHECK("history cap", nt_history_count(t) == 3 && nt_history_row(t, 0, 0)[0].ch == '2' &&
                         nt_history_row(t, 2, 0)[0].ch == '4');
    feed(t, "\033[3J");
    CHECK("ED 3 clears history", nt_history_count(t) == 0);
    n = nt_dump(t, buf, 5);
    CHECK("dump truncates", n > 5 && buf[4] == 0 && memcmp(buf, "size", 4) == 0);
    nt_free(t);
}

/* view_is: nt_dump_view(t, top) must equal want. */
static void view_is(const char *name, nt_term *t, int top, const char *want)
{
    char buf[1024];

    nt_dump_view(t, top, buf, sizeof(buf));
    if (strcmp(buf, want) == 0)
        npass++;
    else
        fail(name, "nt_dump_view text", buf, want);
}

/* nt_dump_view above the live screen: history rows, short rows, a cut wide character. */
static void unit_dump_view(void)
{
    nt_term *t = nt_new(10, 2);

    /* line 1: 8 cells and a wide character in cells 8-9; line 2: bold XY */
    feed(t, "abcdefgh\xe4\xb8\x80\r\n\033[1mXY\033[m\r\nz\r\nw");
    CHECK("view history count", nt_history_count(t) == 2);
    view_is("view top=-2", t, -2,
            "view top=-2 history=2\n"
            "row 0 |abcdefgh\xe4\xb8\x80|\n"
            "row 1 |XY        |\n"
            "attr 1 0-1 bold\n"
            "attr 1 2-9 default\n");
    view_is("view top=-1", t, -1,
            "view top=-1 history=2\n"
            "row 0 |XY        |\n"
            "row 1 |z         |\n"
            "attr 0 0-1 bold\n"
            "attr 0 2-9 default\n");
    /* widen: the history lines keep 10 cells, and the view shows blanks after them */
    nt_resize(t, 12, 2);
    view_is("view short row", t, -2,
            "view top=-2 history=2\n"
            "row 0 |abcdefgh\xe4\xb8\x80  |\n"
            "row 1 |XY          |\n"
            "attr 1 0-1 bold\n"
            "attr 1 2-11 default\n");
    /* narrow to 9: cell 9 is gone, so the wide character in cells 8-9 shows as a blank */
    nt_resize(t, 9, 2);
    view_is("view wide cut", t, -2,
            "view top=-2 history=2\n"
            "row 0 |abcdefgh |\n"
            "row 1 |XY       |\n"
            "attr 1 0-1 bold\n"
            "attr 1 2-8 default\n");
    nt_free(t);
}

static void unit_checks(void)
{
    unit_text();
    unit_replies();
    unit_keys();
    unit_damage();
    unit_damage_model();
    unit_garbage();
    unit_resize();
    unit_dump_view();
    unit_hist();
    unit_select();
    unit_search();
    unit_mouse();
    unit_theme();
}

/* ------------------------------------------------------------ speed */

/* 200 KB of 80-column text (every 8th line coloured), fed as a pty gives it, with a damage pass per read. */
static void perf(void)
{
    static char buf[204800];
    int n = 0, i, k, y, dirty = 0, scrolled = 0, top, bot;
    nt_term *t = nt_new(80, 24);
    clock_t c0, c1;

    for (k = 0; n < (int)sizeof(buf) - 120; k++) {
        if (k % 8 == 0) {
            memcpy(buf + n, "\033[1;32m", 7);
            n += 7;
        }
        for (i = 0; i < 70; i++)
            buf[n++] = (char)('a' + (k + i) % 26);
        if (k % 8 == 0) {
            memcpy(buf + n, "\033[0m", 4);
            n += 4;
        }
        buf[n++] = '\r';
        buf[n++] = '\n';
    }
    c0 = clock();
    for (i = 0; i < n; i += 4096) {
        nt_feed(t, buf + i, n - i < 4096 ? n - i : 4096);
        scrolled += nt_take_scroll(t, &top, &bot);
        for (y = 0; y < 24; y++)
            dirty += nt_dirty(t, y);
        nt_clear_dirty(t);
    }
    c1 = clock();
    printf("perf: %d bytes in %ld ms (CPU), %d reads, %d rows dirty, %d lines scrolled\n", n,
           (long)((c1 - c0) * 1000 / CLOCKS_PER_SEC), (n + 4095) / 4096, dirty, scrolled);
    nt_free(t);
}

/* ------------------------------------------------------------ main */

int main(int argc, char **argv)
{
    int i;
    const char *dname = 0, *uname = 0, *bname = 0;
    char *man, *line, *next, name[256];
    nt_term *t;
    FILE *f;

    for (i = 1; i < argc; i++) {
        if (strcmp(argv[i], "-f") == 0 && i + 1 < argc)
            fixdir = argv[++i];
        else if (strcmp(argv[i], "-d") == 0 && i + 1 < argc)
            dname = argv[++i];
        else if (strcmp(argv[i], "-u") == 0 && i + 1 < argc)
            uname = argv[++i];
        else if (strcmp(argv[i], "-b") == 0 && i + 1 < argc)
            bname = argv[++i];
        else if (strcmp(argv[i], "-p") == 0) {
            perf();
            return 0;
        }
        else {
            fprintf(stderr, "usage: run_tests [-f DIR] [-d NAME | -u NAME | -b NAME | -p]\n");
            return 64;
        }
    }
    if (dname || uname) {
        char *d;
        t = run_fixture(dname ? dname : uname, 1, 0, 0);
        if (!t) {
            fprintf(stderr, "run_tests: no fixture %s\n", dname ? dname : uname);
            return 1;
        }
        d = dump_of(t);
        if (dname) {
            fputs(d, stdout);
        } else {
            f = fopen(path_of(uname, ".dump"), "wb");
            if (!f || fputs(d, f) < 0 || fclose(f) != 0) {
                fprintf(stderr, "run_tests: cannot write %s\n", path_of(uname, ".dump"));
                return 1;
            }
        }
        free(d);
        nt_free(t);
        return 0;
    }
    if (bname) {
        char *s = 0;
        long n = 0;
        t = run_fixture(bname, 1, &s, &n);
        if (!t || !s) {
            fprintf(stderr, "run_tests: no .vt fixture %s\n", bname);
            return 1;
        }
        fwrite(s, 1, (size_t)n, stdout);
        free(s);
        nt_free(t);
        return 0;
    }
    unit_checks();
    man = read_file(path_of("MANIFEST", ""), 0);
    if (!man) {
        fail("MANIFEST", "cannot read the fixture list", 0, 0);
    } else {
        for (line = man; *line; line = next) {
            next = strchr(line, '\n');
            if (next)
                *next++ = 0;
            else
                next = line + strlen(line);
            if (sscanf(line, "%255s", name) != 1 || name[0] == '#')
                continue;
            check_fixture(name);
        }
        free(man);
    }
    printf("PASS %d FAIL %d\n", npass, nfail);
    return nfail ? 1 : 0;
}

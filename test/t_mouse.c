/*
 * t_mouse.c: unit checks for the mouse, paste and quote encoders (M2.3).
 *
 * Each check names the bug it catches. A check that expects "nothing" also
 * expects a real report in the same check, so the M2.0 stubs (which give
 * nothing) fail every check here.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "tests.h"

static char mb[64];             /* the last result */
static int ok;                  /* the current check */
static char got[200], wnt[200]; /* the first mismatch of the current check */

static void hex(char *out, const char *p, int n)
{
    int i, k = 0;

    for (i = 0; i < n && k < 150; i++) {
        unsigned char c = (unsigned char)p[i];
        if (c >= 0x21 && c < 0x7F) {
            out[k++] = (char)c;
        } else {
            sprintf(out + k, "<%02X>", c);
            k += 4;
        }
    }
    out[k] = 0;
}

static void begin(void)
{
    ok = 1;
    got[0] = wnt[0] = 0;
}

static void end(const char *name)
{
    if (ok)
        npass++;
    else
        fail(name, "bytes differ", got[0] ? got : 0, wnt[0] ? wnt : 0);
}

/* The result in mb must be exactly s (sl bytes; sl 0: nothing). */
static void is(int n, const char *s, int sl)
{
    if (n == sl && (n == 0 || memcmp(mb, s, (size_t)n) == 0))
        return;
    if (ok) {
        hex(got, mb, n > 0 && n <= (int)sizeof mb ? n : 0);
        if (n != sl)
            sprintf(got + strlen(got), " (n=%d)", n);
        hex(wnt, s, sl);
        if (!sl)
            strcpy(wnt, "(nothing)");
    }
    ok = 0;
}

static void truth(int cond, const char *what)
{
    if (!cond && ok) {
        strcpy(got, what);
        ok = 0;
    }
}

static int M(nt_term *t, int ev, int btn, int x, int y, int mods)
{
    memset(mb, 0, sizeof mb);
    return nt_mouse(t, ev, btn, x, y, mods, mb, (int)sizeof mb);
}

#define IS(call, s) is((call), s, (int)sizeof(s) - 1)
#define NONE(call) is((call), "", 0)
#define P NT_MOUSE_PRESS
#define R NT_MOUSE_RELEASE
#define D NT_MOUSE_DRAG

/* A wide and tall screen, so the X10 limits come from the encoder, not the size. */
static nt_term *term(const char *modes)
{
    nt_term *t = nt_new(240, 240);

    feed(t, modes);
    return t;
}

static void mouse_checks(void)
{
    nt_term *t;
    int n;

    /* nt_mouse_mode: on for ?9, ?1000, ?1002, ?1003; off with only an encoding. */
    begin();
    t = term("");
    truth(nt_mouse_mode(t) == 0, "mode set with no mode");
    NONE(M(t, P, 0, 1, 1, 0));
    feed(t, "\033[?1006h");
    truth(nt_mouse_mode(t) == 0, "?1006 alone sets a mouse mode");
    NONE(M(t, P, 0, 1, 1, 0));
    feed(t, "\033[?9h");
    truth(nt_mouse_mode(t) != 0, "?9 gives no mouse mode");
    feed(t, "\033[?9l\033[?1000h");
    truth(nt_mouse_mode(t) != 0, "?1000 gives no mouse mode");
    feed(t, "\033[?1000l\033[?1002h");
    truth(nt_mouse_mode(t) != 0, "?1002 gives no mouse mode");
    feed(t, "\033[?1002l\033[?1003h");
    truth(nt_mouse_mode(t) != 0, "?1003 gives no mouse mode");
    feed(t, "\033[?1003l");
    truth(nt_mouse_mode(t) == 0, "reset leaves a mouse mode");
    end("mouse mode: only ?9/?1000/?1002/?1003 turn reports on (catches a report without a mode)");
    nt_free(t);

    /* X10 bytes: CSI M, 32+b, 32+x+1, 32+y+1. */
    begin();
    t = term("\033[?1000h");
    IS(M(t, P, 0, 10, 0, 0), "\033[M +!");
    IS(M(t, P, 0, 9, 4, 0), "\033[M *%");
    end("x10: column 10 gives 11, row 4 gives 5 (catches 0-based coordinates)");

    begin();
    IS(M(t, P, 1, 9, 4, 0), "\033[M!*%");
    IS(M(t, R, 1, 9, 4, 0), "\033[M#*%");
    IS(M(t, P, 2, 9, 4, 0), "\033[M\"*%");
    IS(M(t, R, 2, 9, 4, 0), "\033[M#*%");
    end("x10: release is button 3 (catches the button code in an X10 release)");

    begin();
    IS(M(t, P, 0, 9, 4, 0), "\033[M *%");
    NONE(M(t, D, 0, 10, 4, 0));
    NONE(M(t, D, 0, 11, 5, 0));
    IS(M(t, R, 0, 11, 5, 0), "\033[M#,&");
    end("?1000: press and release, no drag (catches a drag report under ?1000)");
    nt_free(t);

    /* ?9: presses only. */
    begin();
    t = term("\033[?9h");
    IS(M(t, P, 0, 9, 4, 0), "\033[M *%");
    NONE(M(t, D, 0, 10, 4, 0));
    NONE(M(t, R, 0, 10, 4, 0));
    IS(M(t, P, 2, 0, 0, 0), "\033[M\"!!");
    end("?9: presses only (catches a release or drag report under ?9)");
    nt_free(t);

    /* ?1002: one drag report for each new cell, button + 32. */
    begin();
    t = term("\033[?1002h");
    IS(M(t, P, 0, 5, 5, 0), "\033[M &&");
    NONE(M(t, D, 0, 5, 5, 0));
    IS(M(t, D, 0, 5, 6, 0), "\033[M@&'");
    NONE(M(t, D, 0, 5, 6, 0));
    NONE(M(t, D, 0, 5, 6, 0));
    IS(M(t, D, 0, 6, 6, 0), "\033[M@''");
    IS(M(t, D, 0, 5, 5, 0), "\033[M@&&");
    IS(M(t, R, 0, 5, 5, 0), "\033[M#&&");
    end("?1002: one drag for each new cell (catches a drag for every motion, or none)");

    begin();
    IS(M(t, P, 2, 0, 0, 0), "\033[M\"!!");
    IS(M(t, D, 2, 1, 0, 0), "\033[MB\"!");
    end("?1002: right-button drag is 2 + 32 (catches a fixed drag button)");
    nt_free(t);

    begin();
    t = term("\033[?1003h");
    IS(M(t, P, 0, 5, 5, 0), "\033[M &&");
    NONE(M(t, D, 0, 5, 5, 0));
    IS(M(t, D, 0, 5, 6, 0), "\033[M@&'");
    IS(M(t, R, 0, 5, 6, 0), "\033[M#&'");
    end("?1003: same as ?1002 (catches no drag under ?1003)");
    nt_free(t);

    /* X10 limits: 32 + 223 = 255 is the last byte. */
    begin();
    t = term("\033[?1000h");
    IS(M(t, P, 0, 222, 0, 0), "\033[M \377!");
    NONE(M(t, P, 0, 223, 0, 0));
    IS(M(t, P, 0, 0, 222, 0), "\033[M !\377");
    NONE(M(t, P, 0, 0, 223, 0));
    end("x10: column/row 223 is the last (byte 255); 224 gives nothing (catches a wrapped byte)");

    begin();
    IS(M(t, P, 0, 94, 0, 0), "\033[M \177!");
    IS(M(t, P, 0, 95, 0, 0), "\033[M \200!");
    end("x10: column 96 is one raw byte 128 (catches UTF-8 coordinates without ?1005)");
    nt_free(t);

    /* ?1005: UTF-8 coordinates. */
    begin();
    t = term("\033[?1000h\033[?1005h");
    IS(M(t, P, 0, 9, 4, 0), "\033[M *%");
    IS(M(t, R, 0, 9, 4, 0), "\033[M#*%");
    IS(M(t, P, 0, 94, 0, 0), "\033[M \177!");
    IS(M(t, P, 0, 95, 0, 0), "\033[M \302\200!");
    IS(M(t, P, 0, 223, 0, 0), "\033[M \304\200!");
    IS(M(t, P, 0, 0, 223, 0), "\033[M !\304\200");
    end("?1005: column 96 and 224 are two UTF-8 bytes (catches raw bytes or the X10 limit)");

    begin();
    feed(t, "\033[?1000l\033[?1002h");
    IS(M(t, P, 0, 95, 0, 0), "\033[M \302\200!");
    IS(M(t, D, 0, 96, 0, 0), "\033[M@\302\201!");
    IS(M(t, R, 0, 96, 0, 0), "\033[M#\302\201!");
    end("?1005: press, drag and release bytes (catches a drag or release that drops UTF-8)");
    nt_free(t);

    /* The GUI test size: 100 columns, columns 96 to 100. */
    begin();
    t = nt_new(100, 24);
    feed(t, "\033[?1000h");
    IS(M(t, P, 0, 95, 0, 0), "\033[M \200!");
    IS(M(t, P, 0, 99, 23, 0), "\033[M \2048");
    feed(t, "\033[?1005h");
    IS(M(t, P, 0, 95, 0, 0), "\033[M \302\200!");
    IS(M(t, P, 0, 99, 23, 0), "\033[M \302\2048");
    end("100 columns: column 96 and 100 are byte 128+ in X10, two bytes in ?1005 (catches a mixed-up encoding)");
    nt_free(t);

    /* ?1006: CSI < b ; x ; y M|m, release keeps the button, no limit. */
    begin();
    t = term("\033[?1002h\033[?1006h");
    IS(M(t, P, 0, 10, 4, 0), "\033[<0;11;5M");
    IS(M(t, D, 0, 11, 4, 0), "\033[<32;12;5M");
    NONE(M(t, D, 0, 11, 4, 0));
    IS(M(t, R, 0, 11, 4, 0), "\033[<0;12;5m");
    IS(M(t, P, 2, 0, 0, 0), "\033[<2;1;1M");
    IS(M(t, R, 2, 0, 0, 0), "\033[<2;1;1m");
    IS(M(t, P, 1, 238, 239, 0), "\033[<1;239;240M");
    end("?1006: SGR press, drag and release (catches button 3 in an SGR release)");
    nt_free(t);

    /* Modifiers: Shift 4, Meta 8, Control 16. */
    begin();
    t = term("\033[?1000h");
    IS(M(t, P, 0, 0, 0, NT_MOD_SHIFT), "\033[M$!!");
    IS(M(t, P, 0, 0, 0, NT_MOD_META), "\033[M(!!");
    IS(M(t, P, 0, 0, 0, NT_MOD_CTRL), "\033[M0!!");
    IS(M(t, P, 2, 0, 0, NT_MOD_SHIFT | NT_MOD_META | NT_MOD_CTRL), "\033[M>!!");
    IS(M(t, R, 2, 0, 0, NT_MOD_CTRL), "\033[M3!!");
    feed(t, "\033[?1006h");
    IS(M(t, P, 1, 0, 0, NT_MOD_SHIFT), "\033[<5;1;1M");
    IS(M(t, R, 1, 0, 0, NT_MOD_META), "\033[<9;1;1m");
    end("modifiers: Shift 4, Meta 8, Control 16 (catches NT_MOD_* bits passed through)");
    nt_free(t);

    /* A report that does not fit gives nothing, not a cut sequence. */
    begin();
    t = term("\033[?1000h\033[?1006h");
    n = nt_mouse(t, P, 0, 10, 4, 0, mb, 9);
    truth(n == 0, "a cut report");
    IS(M(t, P, 0, 10, 4, 0), "\033[<0;11;5M");
    end("mouse: a report larger than size gives nothing (catches a cut sequence)");
    nt_free(t);

    /* Choice 1: ?9 sends no modifiers (xterm X10 mode). */
    begin();
    t = term("\033[?9h");
    IS(M(t, P, 0, 0, 0, NT_MOD_SHIFT | NT_MOD_CTRL), "\033[M !!");
    end("?9: no modifier bits (catches modifiers in an X10 press)");
    nt_free(t);

    /* Choice 2: when several modes are set, the one that reports the most wins. */
    begin();
    t = term("\033[?9h\033[?1000h");
    IS(M(t, P, 0, 9, 4, 0), "\033[M *%");
    IS(M(t, R, 0, 9, 4, 0), "\033[M#*%");
    end("?9 + ?1000: the release is sent (catches ?9 that hides the ?1000 release)");
    nt_free(t);

    begin();
    t = term("\033[?1000h\033[?1002h");
    IS(M(t, P, 0, 5, 5, 0), "\033[M &&");
    IS(M(t, D, 0, 5, 6, 0), "\033[M@&'");
    IS(M(t, R, 0, 5, 6, 0), "\033[M#&'");
    end("?1000 + ?1002: the drag is sent (catches ?1000 that hides the ?1002 drag)");
    nt_free(t);

    /* Choice 3: x and y are clamped to the screen. */
    begin();
    t = nt_new(80, 24);
    feed(t, "\033[?1000h");
    IS(M(t, P, 0, -5, -5, 0), "\033[M !!");
    IS(M(t, P, 0, 500, 500, 0), "\033[M p8");
    IS(M(t, P, 0, 79, 23, 0), "\033[M p8");
    end("clamp: (-5,-5) is the first cell, (500,500) the last (catches a missing clamp)");
    nt_free(t);

    /* Choice 4: a button outside 0..2 gives nothing (no wheel in v1). */
    begin();
    t = term("\033[?1000h");
    NONE(M(t, P, 3, 1, 1, 0));
    NONE(M(t, P, -1, 1, 1, 0));
    NONE(M(t, R, 3, 1, 1, 0));
    IS(M(t, P, 2, 1, 1, 0), "\033[M\"\"\"");
    end("button 3 and -1 give nothing (catches a report with button 3 or a negative button)");
    nt_free(t);

    /* Choice 6: ?1005 reaches 2015 columns (value 2047); above that gives nothing. */
    begin();
    t = nt_new(2100, 2);
    feed(t, "\033[?1000h\033[?1005h");
    IS(M(t, P, 0, 2013, 0, 0), "\033[M \337\276!");
    IS(M(t, P, 0, 2014, 0, 0), "\033[M \337\277!");
    NONE(M(t, P, 0, 2015, 0, 0));
    NONE(M(t, P, 0, 2099, 1, 0));
    end("?1005: column 2015 is the last (bytes DF BF), 2016 gives nothing (catches a wrong limit)");
    nt_free(t);

    /* A drag needs a button down (xterm ?1002): t->mouse_btn. */
    begin();
    t = term("\033[?1002h");
    NONE(M(t, D, 0, 5, 6, 0));
    IS(M(t, P, 0, 5, 5, 0), "\033[M &&");
    IS(M(t, D, 0, 5, 6, 0), "\033[M@&'");
    IS(M(t, R, 0, 5, 6, 0), "\033[M#&'");
    NONE(M(t, D, 0, 6, 6, 0));
    IS(M(t, P, 2, 7, 7, 0), "\033[M\"((");
    IS(M(t, D, 2, 8, 7, 0), "\033[MB)(");
    end("drag: no report with no button down or after a release (catches a drag without a press)");
    nt_free(t);
}

static void paste_checks(void)
{
    nt_term *t = nt_new(80, 24);
    char out[256], *big, *bout;
    int n, len, i, good;

    /* The result must be exactly s. */
#define PASTE(in, s) do { \
        memset(out, 0, sizeof out); \
        n = nt_paste(t, in, (int)sizeof(in) - 1, out, (int)sizeof out); \
        memcpy(mb, out, sizeof mb); \
        is(n, s, (int)sizeof(s) - 1); \
    } while (0)

    begin();
    PASTE("a\033[31mb\033", "a[31mb");
    end("paste: every ESC is removed (catches an escape sequence passed to the pty)");

    begin();
    PASTE("a\r\nb\nc\rd\n\ne\r\n", "a\rb\rc\rd\r\re\r");
    end("paste: CR LF and LF become one CR (catches CR CR or a kept LF)");

    begin();
    PASTE("x\ny", "x\ry");
    feed(t, "\033[?2004h");
    PASTE("x\ny", "\033[200~x\ry\033[201~");
    feed(t, "\033[?2004l");
    PASTE("x", "x");
    end("paste: ESC[200~/ESC[201~ only under ?2004 (catches brackets always or never)");

    begin();
    feed(t, "\033[?2004h");
    PASTE("a\033[201~b\033[200~c", "\033[200~a[201~b[200~c\033[201~");
    end("paste: an ESC[201~ in the text does not end the paste early");
    feed(t, "\033[?2004l");

    /* Choice 5: a buffer that is too small gives nothing, not a cut paste. */
    begin();
    n = nt_paste(t, "a\nb", 3, out, 2);
    truth(n == 0, "paste into size 2");
    n = nt_paste(t, "a\nb", 3, out, 3);
    truth(n == 3 && memcmp(out, "a\rb", 3) == 0, "paste into size 3");
    end("paste: a buffer that is too small gives nothing (catches a cut paste)");

    /* 64 KB under ?2004 into a buffer of exactly len + 12 (ASan guards the end). */
    len = 65536;
    big = (char *)malloc((size_t)len);
    bout = (char *)malloc((size_t)len + 12);
    for (i = 0; i < len; i++)
        big[i] = (char)('a' + i % 26);
    feed(t, "\033[?2004h");
    n = nt_paste(t, big, len, bout, len + 12);
    good = n == len + 12 && memcmp(bout, "\033[200~", 6) == 0 &&
           memcmp(bout + 6, big, (size_t)len) == 0 &&
           memcmp(bout + 6 + len, "\033[201~", 6) == 0;
    CHECK("paste: 64 KB under ?2004 fits in len + 12 (catches a fixed buffer or a cut paste)", good);
    free(big);
    free(bout);
    nt_free(t);
#undef PASTE
}

static void quote_checks(void)
{
    char out[64];
    int n;

#define QUOTE(path, s) do { \
        memset(out, 'X', sizeof out); \
        n = nt_shell_quote(path, out, (int)sizeof out); \
        memcpy(mb, out, sizeof mb); \
        is(n, s, (int)sizeof(s) - 1); \
        truth(out[sizeof(s) - 1] == 0, "no NUL"); \
    } while (0)

    begin();
    QUOTE("/tmp/a b", "'/tmp/a b'");
    end("quote: a space stays inside one word (catches no quotes)");

    begin();
    QUOTE("/tmp/it's", "'/tmp/it'\\''s'");
    QUOTE("''", "''\\'''\\'''");
    end("quote: each ' becomes '\\'' (catches a ' that ends the word)");

    begin();
    QUOTE("", "''");
    end("quote: an empty name gives '' (catches an empty word that the shell drops)");

    begin();
    memset(out, 'X', sizeof out);
    n = nt_shell_quote("abcdef", out, 4);
    truth(n == 8, "full length not returned");
    truth(memcmp(out, "'ab\0X", 5) == 0, "not cut with a NUL at size");
    end("quote: a small buffer is cut with a NUL and the full length returned (catches an overrun)");
#undef QUOTE
}

void unit_mouse(void)
{
    mouse_checks();
    paste_checks();
    quote_checks();
}

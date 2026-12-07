/*
 * t_theme.c: unit checks for themes (M4.1): the theme file parser and formatter,
 * the built-in themes, nt_theme_apply, RIS and the default cursor.
 *
 * Each check names the bug it catches. The RIS checks fail on the core before
 * M4.1 (RIS kept OSC 4 colours). C89, for the Mac and the guest cc.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "tests.h"

static char err[256];

static int theme_eq(const nt_theme *a, const nt_theme *b)
{
    int i;

    if (strcmp(a->name, b->name) != 0 || a->fg != b->fg || a->bg != b->bg ||
        a->cursor != b->cursor || a->cursor_text != b->cursor_text ||
        a->selection != b->selection || a->selection_text != b->selection_text)
        return 0;
    for (i = 0; i < 16; i++)
        if (a->ansi[i] != b->ansi[i])
            return 0;
    return 1;
}

static int parse_str(nt_theme *th, const char *s)
{
    return nt_theme_parse(th, s, (int)strlen(s), err, (int)sizeof(err));
}

/* The error text starts with "line N: " (N > 0). */
static int err_has_line(void)
{
    const char *p = err;

    if (strncmp(p, "line ", 5) != 0)
        return 0;
    p += 5;
    if (*p < '1' || *p > '9')
        return 0;
    while (*p >= '0' && *p <= '9')
        p++;
    return p[0] == ':' && p[1] == ' ';
}

/* parse s: it must fail with exactly the error want and leave th as it was. */
static void bad(const char *name, const char *s, const char *want)
{
    nt_theme th, before;

    nt_theme_default(&th);
    before = th;
    err[0] = 0;
    if (parse_str(&th, s) != -1)
        fail(name, "the parse did not fail", s, want);
    else if (strcmp(err, want) != 0)
        fail(name, "wrong error", err, want);
    else if (!theme_eq(&th, &before))
        fail(name, "a failed parse changed the theme", 0, 0);
    else
        npass++;
}

static unsigned int lcg = 12345;

static unsigned int rnd(unsigned int n)
{
    lcg = lcg * 1103515245U + 12345U;
    return (lcg >> 16) % n;
}

static void unit_theme_builtins(void)
{
    nt_theme def, th;
    nt_term *t;
    const char *text;
    int i, k, len, ok, rbrace;
    static const char *names[5] = { "Classic", "Dusk", "Graphite", "Paper", "Tokyo Night" };
    /* Tokyo Night (M5.6): the upstream values as they are (themes/CREDITS.txt). */
    static const unsigned int tokyo[16] = {
        0x15161E, 0xF7768E, 0x9ECE6A, 0xE0AF68, 0x7AA2F7, 0xBB9AF7, 0x7DCFFF, 0xA9B1D6,
        0x414868, 0xFF899D, 0x9FE044, 0xFABA4A, 0x8DB0FF, 0xC7A9FF, 0xA4DAFF, 0xC0CAF5
    };

    nt_theme_default(&def);
    t = nt_new(10, 2);
    ok = strcmp(def.name, "Classic") == 0 && def.cursor_text == 0x000000 &&
         def.selection == NT_THEME_NONE && def.selection_text == NT_THEME_NONE;
    for (i = 0; i < 16; i++)
        if (def.ansi[i] != nt_rgb(t, NT_COLOR_INDEX(i), 1))
            ok = 0;
    /* A default that drifts from nt_new's colours would change today's pixels. */
    CHECK("theme default = nt_new colours", ok && def.fg == nt_rgb(t, NT_COLOR_DEFAULT, 1) &&
          def.bg == nt_rgb(t, NT_COLOR_DEFAULT, 0) && def.cursor == nt_cursor_rgb(t) &&
          def.fg == 0xE5E5E5 && def.bg == 0x000000);
    nt_free(t);

    CHECK("builtin count 5", nt_builtin_theme_count() == 5);
    CHECK("builtin out of range", nt_builtin_theme_text(5, &len) == 0 && len == 0 &&
          nt_builtin_theme_text(-1, &len) == 0);
    for (i = 0; i < nt_builtin_theme_count() && i < 5; i++) {
        text = nt_builtin_theme_text(i, &len);
        /* Start from values that are not colours: every one of the 19 keys must set its slot. */
        memset(&th, 0, sizeof(th));
        for (k = 0; k < 16; k++)
            th.ansi[k] = 0x12345678U;
        th.fg = th.bg = th.cursor = 0x12345678U;
        th.cursor_text = th.selection = th.selection_text = NT_THEME_NONE;
        err[0] = 0;
        ok = text && nt_theme_parse(&th, text, len, err, (int)sizeof(err)) == 0;
        if (!ok)
            fail(names[i], "a built-in theme does not parse", err, 0);
        ok = ok && strcmp(th.name, names[i]) == 0 && th.fg <= 0xFFFFFF && th.bg <= 0xFFFFFF &&
             th.cursor <= 0xFFFFFF;
        for (k = 0; k < 16; k++)
            if (th.ansi[k] > 0xFFFFFF)
                ok = 0;
        CHECK(names[i], ok);
        if (i == 0)
            CHECK("Classic plist = nt_theme_default", theme_eq(&th, &def));
        if (i == 4) {
            ok = ok && th.fg == 0xC0CAF5 && th.bg == 0x1A1B26 && th.cursor == 0xC0CAF5 &&
                 th.cursor_text == 0x1A1B26 && th.selection == 0x283457 && th.selection_text == 0xC0CAF5;
            for (k = 0; k < 16; k++)
                if (th.ansi[k] != tokyo[k])
                    ok = 0;
            CHECK("Tokyo Night plist = the upstream values", ok);
        }
        if (text) {
            /* Every cut of the file before its '}' is an error, never a crash. */
            rbrace = len;
            while (rbrace > 0 && text[rbrace - 1] != '}')
                rbrace--;
            ok = rbrace > 0;
            for (k = 0; k < rbrace; k++) {
                nt_theme_default(&th);
                err[0] = 0;
                if (nt_theme_parse(&th, text, k, err, (int)sizeof(err)) != -1 || !err_has_line()) {
                    ok = 0;
                    break;
                }
            }
            CHECK("truncated built-in gives -1", ok);
        }
    }
}

static void unit_theme_format(void)
{
    nt_theme th, back;
    char buf[2048], small[16];
    int i, n, ok = 1;
    const char *text;
    int len;

    /* format then parse gives the same theme, for each built-in */
    for (i = 0; i < nt_builtin_theme_count(); i++) {
        text = nt_builtin_theme_text(i, &len);
        nt_theme_default(&th);
        nt_theme_parse(&th, text, len, 0, 0);
        n = nt_theme_format(&th, buf, (int)sizeof(buf));
        nt_theme_default(&back);
        if (n <= 0 || n >= (int)sizeof(buf) || nt_theme_parse(&back, buf, n, err, (int)sizeof(err)) != 0 ||
            !theme_eq(&th, &back))
            ok = 0;
    }
    CHECK("format then parse: built-ins", ok);

    /* every optional colour set, and a name with a quote and a backslash */
    nt_theme_default(&th);
    strcpy(th.name, "My \"odd\" \\ theme");
    th.cursor_text = 0x010203;
    th.selection = 0xA0B0C0;
    th.selection_text = 0x0A0B0C;
    th.ansi[15] = 0xFEDCBA;
    n = nt_theme_format(&th, buf, (int)sizeof(buf));
    memset(&back, 0, sizeof(back));
    nt_theme_default(&back);
    CHECK("format then parse: all keys", nt_theme_parse(&back, buf, n, err, (int)sizeof(err)) == 0 &&
          theme_eq(&th, &back));
    CHECK("format: colour text", strstr(buf, "    Color15 = \"#FEDCBA\";\n") != 0 &&
          strstr(buf, "    Selection = \"#A0B0C0\";\n") != 0);
    nt_theme_default(&th);
    n = nt_theme_format(&th, buf, (int)sizeof(buf));
    CHECK("format: inverse selection, black cursor text", strstr(buf, "    Selection = \"inverse\";\n") != 0 &&
          strstr(buf, "    CursorText = \"#000000\";\n") != 0);

    /* snprintf rules: the full length, a NUL in the last byte, nothing past size */
    memset(small, 'x', sizeof(small));
    i = nt_theme_format(&th, small, 8);
    CHECK("format: snprintf rules", i == n && small[7] == 0 && memcmp(small, buf, 7) == 0 &&
          small[8] == 'x');
    CHECK("format: size 0", nt_theme_format(&th, 0, 0) == n);
}

static void unit_theme_parse(void)
{
    nt_theme th;
    char *big, want[64];
    int i, n, ok, r;
    static const char alpha[] = "{}=;\"\\/* \n\tabcCol0r#9AFf(),";

    /* the subset: comments, bare words, quoted keys, any order */
    nt_theme_default(&th);
    CHECK("parse: bare and quoted", parse_str(&th,
          "// a comment\n{ /* one */ Background = 102030; \"Foreground\" = \"#a0b0C0\";\n"
          "Color3 = #010203; Selection = inverse; } // end\n") == 0 &&
          th.bg == 0x102030 && th.fg == 0xA0B0C0 && th.ansi[3] == 0x010203 &&
          th.selection == NT_THEME_NONE && th.cursor == 0xE5E5E5);
    nt_theme_default(&th);
    CHECK("parse: unknown key skipped", parse_str(&th, "{ Bogus = \"1\"; Colors = x; Background = \"#FFFFFF\"; }") == 0 &&
          th.bg == 0xFFFFFF);
    nt_theme_default(&th);
    CHECK("parse: empty dictionary", parse_str(&th, " {\n}\n") == 0 && th.bg == 0);
    nt_theme_default(&th);
    CHECK("parse: escapes in a name", parse_str(&th, "{ Name = \"a\\\"b\\\\c\"; }") == 0 &&
          strcmp(th.name, "a\"b\\c") == 0);

    /* errors: -1, "line N: reason", and th unchanged */
    bad("parse: no ';'", "{ Name = \"X\" }", "line 1: expected ';'");
    bad("parse: bad colour", "{\n  Foreground = \"#000000\";\n  Background = \"#12345G\";\n}",
        "line 3: bad value for Background");
    bad("parse: short colour", "{ Color1 = \"#12345\"; }", "line 1: bad value for Color1");
    bad("parse: no '='", "{ Name \"X\"; }", "line 1: expected '='");
    bad("parse: no '{'", "Name = X;", "line 1: expected '{'");
    bad("parse: nested dictionary", "{\n Colors = { Background = \"#000000\"; };\n}",
        "line 2: nested dictionary");
    bad("parse: array", "{ Color1 = (1, 2); }", "line 1: array");
    bad("parse: open comment", "{ /* never closed }", "line 1: comment not closed");
    bad("parse: open comment, newline at the end", "{ /* never\nclosed }\n", "line 3: comment not closed");
    bad("parse: open string", "{ Name = \"abc; }", "line 1: string not closed");
    bad("parse: bad escape", "{ Name = \"a\\nb\"; }", "line 1: bad escape (only \\\" and \\\\)");
    bad("parse: text after", "{ }\nx", "line 2: text after '}'");
    bad("parse: truncated", "{ Background = \"#FFFFFF\";\n", "line 2: unexpected end of file");
    bad("parse: empty", "", "line 1: unexpected end of file");
    bad("parse: empty name", "{ Name = \"\"; }", "line 1: bad value for Name");
    bad("parse: name with a tab", "{ Name = \"a\tb\"; }", "line 1: bad value for Name");
    bad("parse: name over 63", "{ Name = \"0123456789012345678901234567890123456789012345678901234567890123\"; }",
        "line 1: bad value for Name");
    /* a later error drops the pairs before it */
    bad("parse: all or nothing", "{ Background = \"#FFFFFF\"; Foreground = \"red\"; }",
        "line 1: bad value for Foreground");
    {
        static const char nul[] = { '{', ' ', 0, ' ', '}' };
        nt_theme_default(&th);
        CHECK("parse: NUL byte", nt_theme_parse(&th, nul, 5, err, (int)sizeof(err)) == -1 &&
              strcmp(err, "line 1: NUL byte") == 0);
    }

    big = (char *)malloc(70000);
    if (!big) {
        fail("parse: memory", "malloc", 0, 0);
        return;
    }
    /* a string of 255 bytes is fine; 256 is an error */
    strcpy(big, "{ Bogus = \"");
    n = (int)strlen(big);
    memset(big + n, 'a', 255);
    strcpy(big + n + 255, "\"; }");
    nt_theme_default(&th);
    CHECK("parse: 255-byte string", parse_str(&th, big) == 0);
    memset(big + n, 'a', 256);
    strcpy(big + n + 256, "\"; }");
    bad("parse: 256-byte string", big, "line 1: string over 255 bytes");
    memset(big + 2, 'k', 300);
    strcpy(big + 302, " = x; }");
    bad("parse: 300-byte bare key", big, "line 1: string over 255 bytes");

    /* 200 pairs are fine; 201 are an error */
    strcpy(big, "{\n");
    for (i = 0; i < 200; i++)
        strcat(big, "K = V;\n");
    strcat(big, "}");
    nt_theme_default(&th);
    CHECK("parse: 200 pairs", parse_str(&th, big) == 0);
    big[strlen(big) - 1] = 0;
    strcat(big, "K = V;\n}");
    bad("parse: 201 pairs", big, "line 202: over 200 pairs");

    /* over 64 KB: an error before any parse */
    memset(big, ' ', 65537);
    big[0] = '{';
    big[65536] = '}';
    nt_theme_default(&th);
    CHECK("parse: 64 KB is the limit", nt_theme_parse(&th, big, 65537, err, (int)sizeof(err)) == -1 &&
          strcmp(err, "line 1: file over 64 KB") == 0);
    big[65535] = '}';
    CHECK("parse: 64 KB file", nt_theme_parse(&th, big, 65536, err, (int)sizeof(err)) == 0);

    /* 64 KB of random bytes: -1 with a line number (ASan in make test checks the reads) */
    for (i = 0; i < 65536; i++)
        big[i] = (char)rnd(256);
    nt_theme_default(&th);
    err[0] = 0;
    CHECK("parse: 64 KB random bytes", nt_theme_parse(&th, big, 65536, err, (int)sizeof(err)) == -1 &&
          err_has_line());

    /* short strings of plist characters: any result, but -1 always names a line */
    ok = 1;
    for (i = 0; i < 3000; i++) {
        n = 1 + (int)rnd(200);
        big[0] = '{';
        for (r = 1; r < n; r++)
            big[r] = alpha[rnd(sizeof(alpha) - 1)];
        nt_theme_default(&th);
        err[0] = 0;
        r = nt_theme_parse(&th, big, n, err, (int)sizeof(err));
        if (r != 0 && (r != -1 || !err_has_line()))
            ok = 0;
    }
    CHECK("parse: plist-character noise", ok);

    /* The same at 64 KB, after a '{': random bytes stop at the first byte, these do not */
    big[0] = '{';
    for (i = 1; i < 65536; i++)
        big[i] = alpha[rnd(sizeof(alpha) - 1)];
    nt_theme_default(&th);
    err[0] = 0;
    r = nt_theme_parse(&th, big, 65536, err, (int)sizeof(err));
    CHECK("parse: 64 KB plist-character noise", r == 0 || (r == -1 && err_has_line()));
    /* A comment that runs to the end of 64 KB: every byte is read, the line count is right */
    memcpy(big, "{ /*", 4);
    n = 1;
    for (i = 4; i < 65536; i++) {
        big[i] = (char)rnd(256);
        if (big[i] == '*')
            big[i] = '+';
        if (big[i] == '\n')
            n++;
    }
    sprintf(want, "line %d: comment not closed", n);
    nt_theme_default(&th);
    CHECK("parse: 64 KB open comment", nt_theme_parse(&th, big, 65536, err, (int)sizeof(err)) == -1 &&
          strcmp(err, want) == 0);
    /* 64 KB of // comments, then a theme: the parse reaches the end and succeeds */
    for (i = 0; i + 8 <= 65536 - 40; i += 8)
        memcpy(big + i, "// abc\n ", 8);
    memset(big + i, ' ', (size_t)(65536 - i));
    memcpy(big + 65536 - 32, "{ Background = \"#010203\"; }", 27);
    nt_theme_default(&th);
    CHECK("parse: 64 KB of comments", nt_theme_parse(&th, big, 65536, err, (int)sizeof(err)) == 0 &&
          th.bg == 0x010203);
    /* a small error buffer gets a cut, NUL-ended text */
    nt_theme_default(&th);
    memset(err, 'x', sizeof(err));
    CHECK("parse: small err buffer", nt_theme_parse(&th, "{", 1, err, 6) == -1 && strcmp(err, "line ") == 0 &&
          err[6] == 'x');
    CHECK("parse: no err buffer", nt_theme_parse(&th, "{", 1, 0, 0) == -1);
    free(big);
}

static void unit_theme_set(void)
{
    nt_theme th;
    unsigned int rgb = 0;

    nt_theme_default(&th);
    CHECK("set Background", nt_theme_set(&th, "Background", "#FFFFFF") == 0 && th.bg == 0xFFFFFF);
    CHECK("set bad key", nt_theme_set(&th, "Bogus", "#FFFFFF") == -1 && th.bg == 0xFFFFFF);
    CHECK("set bad value", nt_theme_set(&th, "Background", "white") == -1 && th.bg == 0xFFFFFF);
    CHECK("set Color15", nt_theme_set(&th, "Color15", "123456") == 0 && th.ansi[15] == 0x123456);
    CHECK("set Color16 and Color01", nt_theme_set(&th, "Color16", "123456") == -1 &&
          nt_theme_set(&th, "Color01", "123456") == -1 && nt_theme_set(&th, "Color", "123456") == -1);
    CHECK("set Selection", nt_theme_set(&th, "Selection", "#010101") == 0 && th.selection == 0x010101 &&
          nt_theme_set(&th, "Selection", "inverse") == 0 && th.selection == NT_THEME_NONE);
    CHECK("set CursorText inverse is bad", nt_theme_set(&th, "CursorText", "inverse") == -1);
    CHECK("parse colour", nt_parse_color("#a0B0c0", &rgb) == 0 && rgb == 0xA0B0C0 &&
          nt_parse_color("0A0B0C", &rgb) == 0 && rgb == 0x0A0B0C);
    CHECK("parse colour bad", nt_parse_color("#A0B0C", &rgb) == -1 && nt_parse_color("#A0B0C0F", &rgb) == -1 &&
          nt_parse_color("", &rgb) == -1 && nt_parse_color("#", &rgb) == -1 &&
          nt_parse_color(" A0B0C0", &rgb) == -1 && nt_parse_color(0, &rgb) == -1 && rgb == 0x0A0B0C);
}

/* The OSC reply for a colour: ESC ] prefix rgb:RRRR/GGGG/BBBB, then BEL or ST. */
static void color_reply(char *buf, const char *prefix, unsigned int rgb, int bel)
{
    unsigned int r = (rgb >> 16) & 0xFF, g = (rgb >> 8) & 0xFF, b = rgb & 0xFF;

    sprintf(buf, "\033]%srgb:%02x%02x/%02x%02x/%02x%02x%s", prefix, r, r, g, g, b, b, bel ? "\007" : "\033\\");
}

static int reply_is(nt_term *t, const char *want)
{
    char buf[256];
    int n = nt_reply(t, buf, (int)sizeof(buf));

    return n == (int)strlen(want) && memcmp(buf, want, (size_t)n) == 0;
}

static int all_dirty(nt_term *t)
{
    int y;

    for (y = 0; y < nt_rows(t); y++)
        if (!nt_dirty(t, y))
            return 0;
    return 1;
}

static void unit_theme_apply(void)
{
    nt_theme paper;
    nt_term *t;
    const char *text;
    char want[64];
    int len, x, y;

    nt_theme_default(&paper);
    text = nt_builtin_theme_text(3, &len);
    if (!text || nt_theme_parse(&paper, text, len, err, (int)sizeof(err)) != 0 ||
        strcmp(paper.name, "Paper") != 0) {
        fail("apply", "no Paper theme", err, 0);
        return;
    }

    /* RIS without a theme: the xterm colours come back (the core kept OSC 4 before M4.1) */
    t = nt_new(20, 4);
    feed(t, "\033]4;1;#123456\007\033]11;#202020\007");
    nt_take_events(t);
    feed(t, "\033c");
    CHECK("RIS restores OSC 4 colour", nt_rgb(t, NT_COLOR_INDEX(1), 1) == 0xCD0000);
    CHECK("RIS restores OSC 11 colour", nt_rgb(t, NT_COLOR_DEFAULT, 0) == 0x000000);
    CHECK("RIS colour change sets NT_EV_COLORS", (nt_take_events(t) & NT_EV_COLORS) != 0);
    feed(t, "\033c");
    CHECK("RIS with no colour change: no NT_EV_COLORS", (nt_take_events(t) & NT_EV_COLORS) == 0);
    nt_free(t);

    t = nt_new(20, 4);
    nt_take_events(t);
    nt_clear_dirty(t);
    nt_theme_apply(t, &paper);
    CHECK("apply: palette 1", nt_rgb(t, NT_COLOR_INDEX(1), 1) == paper.ansi[1] && paper.ansi[1] != 0xCD0000);
    CHECK("apply: palette 15", nt_rgb(t, NT_COLOR_INDEX(15), 1) == paper.ansi[15]);
    CHECK("apply: 208 stays the cube", nt_rgb(t, NT_COLOR_INDEX(208), 1) == 0xFF8700);
    CHECK("apply: fg bg cursor", nt_rgb(t, NT_COLOR_DEFAULT, 1) == paper.fg &&
          nt_rgb(t, NT_COLOR_DEFAULT, 0) == paper.bg && nt_cursor_rgb(t) == paper.cursor);
    CHECK("apply: all rows dirty", all_dirty(t));
    CHECK("apply: no event", nt_take_events(t) == 0);

    /* the theme copies: OSC 104/110/111/112 go back to the theme, not to xterm */
    feed(t, "\033]4;1;#123456\007");
    CHECK("apply: OSC 4 changes 1", nt_rgb(t, NT_COLOR_INDEX(1), 1) == 0x123456);
    feed(t, "\033]104\007");
    CHECK("apply: OSC 104 gives the theme colour 1", nt_rgb(t, NT_COLOR_INDEX(1), 1) == paper.ansi[1]);
    feed(t, "\033]4;2;#123456\007\033]104;2\007");
    CHECK("apply: OSC 104;2 gives the theme colour 2", nt_rgb(t, NT_COLOR_INDEX(2), 1) == paper.ansi[2]);
    feed(t, "\033]10;#111111\007\033]11;#222222\007\033]12;#333333\007\033]110\007\033]111\007\033]112\007");
    CHECK("apply: OSC 110-112 give the theme", nt_rgb(t, NT_COLOR_DEFAULT, 1) == paper.fg &&
          nt_rgb(t, NT_COLOR_DEFAULT, 0) == paper.bg && nt_cursor_rgb(t) == paper.cursor);
    nt_reply(t, err, (int)sizeof(err));
    feed(t, "\033]11;?\007");
    color_reply(want, "11;", paper.bg, 1);
    CHECK("apply: OSC 11 query answers the theme", reply_is(t, want));
    feed(t, "\033]4;1;?\033\\");
    color_reply(want, "4;1;", paper.ansi[1], 0);
    CHECK("apply: OSC 4 query answers the theme", reply_is(t, want));

    /* RIS after a theme: the theme colours, not xterm's */
    feed(t, "\033]4;1;#123456\007\033]11;#202020\007\033c");
    CHECK("apply: RIS gives the theme colour 1", nt_rgb(t, NT_COLOR_INDEX(1), 1) == paper.ansi[1]);
    CHECK("apply: RIS gives the theme bg", nt_rgb(t, NT_COLOR_DEFAULT, 0) == paper.bg);
    /* a second apply replaces the first, and OSC changes are lost */
    feed(t, "\033]4;5;#123456\007");
    nt_theme_default(&paper);
    nt_theme_apply(t, &paper);
    CHECK("apply: Classic again", nt_rgb(t, NT_COLOR_INDEX(1), 1) == 0xCD0000 &&
          nt_rgb(t, NT_COLOR_INDEX(5), 1) == 0xCD00CD && nt_rgb(t, NT_COLOR_DEFAULT, 0) == 0);
    nt_free(t);

    /* the default cursor */
    t = nt_new(20, 4);
    CHECK("cursor: nt_new block steady", nt_cursor_shape(t) == NT_CURSOR_BLOCK && nt_cursor_blink(t) == 0);
    nt_cursor(t, &x, &y);
    nt_clear_dirty(t);
    nt_set_cursor_default(t, NT_CURSOR_UNDERLINE, 1);
    CHECK("cursor: default at once", nt_cursor_shape(t) == NT_CURSOR_UNDERLINE && nt_cursor_blink(t) == 1);
    CHECK("cursor: default marks the cursor row", nt_dirty(t, y));
    feed(t, "\033[2 q");
    CHECK("cursor: DECSCUSR 2 block", nt_cursor_shape(t) == NT_CURSOR_BLOCK && nt_cursor_blink(t) == 0);
    feed(t, "\033[0 q");
    CHECK("cursor: DECSCUSR 0 default", nt_cursor_shape(t) == NT_CURSOR_UNDERLINE && nt_cursor_blink(t) == 1);
    feed(t, "\033[2 q\033c");
    CHECK("cursor: RIS default", nt_cursor_shape(t) == NT_CURSOR_UNDERLINE && nt_cursor_blink(t) == 1);
    feed(t, "\033[?12l");
    CHECK("cursor: ?12l stops the blink", nt_cursor_blink(t) == 0);
    feed(t, "\033c\033[?12$p");
    CHECK("cursor: RIS gives the default blink", nt_cursor_blink(t) == 1 && reply_is(t, "\033[?12;1$y"));
    feed(t, "\033[6 q");
    nt_set_cursor_default(t, NT_CURSOR_BLOCK, 0);
    CHECK("cursor: the program's DECSCUSR stays", nt_cursor_shape(t) == NT_CURSOR_BAR);
    nt_set_cursor_default(t, 99, 7);
    feed(t, "\033[0 q");
    CHECK("cursor: bad shape gives block", nt_cursor_shape(t) == NT_CURSOR_BLOCK && nt_cursor_blink(t) == 1);
    nt_free(t);
}

void unit_theme(void)
{
    unit_theme_builtins();
    unit_theme_format();
    unit_theme_parse();
    unit_theme_set();
    unit_theme_apply();
}

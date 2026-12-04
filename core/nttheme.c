/*
 * nttheme.c: themes. The theme file parser and formatter, the colour parser and
 * the built-in theme files (nttheme_tab.h, made by tools/gen-themes.py from
 * themes/NAME.plist). nt_theme_apply is in ntreply.c, next to the palette.
 *
 * The parser reads a subset of the old-style property list: one dictionary,
 * "Key = value;" pairs, bare words or quoted strings, comments. It never reads
 * past len and keeps every string in a fixed buffer, so bad input gives -1.
 */
#include <string.h>
#include "ntint.h"
#include "nttheme_tab.h"

#define TH_MAX_LEN   65536      /* input bytes */
#define TH_MAX_PAIRS 200
#define TH_MAX_STR   255        /* bytes in one key or value */

/* xterm 0..15: the same values as nt_new (ntreply.c). t_theme.c checks that they agree. */
static const unsigned int xterm16[16] = {
    0x000000, 0xCD0000, 0x00CD00, 0xCDCD00, 0x0000EE, 0xCD00CD, 0x00CDCD, 0xE5E5E5,
    0x7F7F7F, 0xFF0000, 0x00FF00, 0xFFFF00, 0x5C5CFF, 0xFF00FF, 0x00FFFF, 0xFFFFFF
};

void nt_theme_default(nt_theme *th)
{
    int i;

    memset(th, 0, sizeof(*th));
    memcpy(th->name, "Classic", 8);
    for (i = 0; i < 16; i++)
        th->ansi[i] = xterm16[i];
    th->fg = 0xE5E5E5;
    th->bg = 0x000000;
    th->cursor = 0xE5E5E5;
    th->cursor_text = 0x000000;   /* Classic.plist CursorText */
    th->selection = NT_THEME_NONE;
    th->selection_text = NT_THEME_NONE;
}

/* ------------------------------------------------------------ colours and keys */

static int hexdigit(int c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

int nt_parse_color(const char *s, unsigned int *rgb)
{
    unsigned int v = 0;
    int i, d;

    if (!s)
        return -1;
    if (*s == '#')
        s++;
    for (i = 0; i < 6; i++) {
        d = hexdigit((unsigned char)s[i]);
        if (d < 0)
            return -1;
        v = v * 16 + (unsigned int)d;
    }
    if (s[6])
        return -1;
    *rgb = v;
    return 0;
}

/* The slot of a colour key, or 0 when key is not a colour key. */
static unsigned int *color_slot(nt_theme *th, const char *key)
{
    int i;

    if (strcmp(key, "Foreground") == 0) return &th->fg;
    if (strcmp(key, "Background") == 0) return &th->bg;
    if (strcmp(key, "Cursor") == 0) return &th->cursor;
    if (strcmp(key, "CursorText") == 0) return &th->cursor_text;
    if (strcmp(key, "Selection") == 0) return &th->selection;
    if (strcmp(key, "SelectionText") == 0) return &th->selection_text;
    if (strncmp(key, "Color", 5) != 0)
        return 0;
    /* Color0..Color15, no leading zero. */
    key += 5;
    if (key[0] >= '0' && key[0] <= '9' && !key[1])
        return &th->ansi[key[0] - '0'];
    if (key[0] == '1' && key[1] >= '0' && key[1] <= '5' && !key[2]) {
        i = 10 + (key[1] - '0');
        return &th->ansi[i];
    }
    return 0;
}

/* 0 set, 1 unknown key, -1 bad value. */
static int set_key(nt_theme *th, const char *key, const char *value)
{
    unsigned int *slot, rgb;
    const unsigned char *p;
    size_t n;

    if (strcmp(key, "Name") == 0) {
        n = strlen(value);
        if (n == 0 || n >= sizeof(th->name))
            return -1;
        for (p = (const unsigned char *)value; *p; p++)
            if (*p < 0x20 || *p == 0x7F)
                return -1;
        memcpy(th->name, value, n + 1);
        return 0;
    }
    slot = color_slot(th, key);
    if (!slot)
        return 1;
    if (slot == &th->selection && strcmp(value, "inverse") == 0) {
        *slot = NT_THEME_NONE;
        return 0;
    }
    if (nt_parse_color(value, &rgb) < 0)
        return -1;
    *slot = rgb;
    return 0;
}

int nt_theme_set(nt_theme *th, const char *key, const char *value)
{
    if (!th || !key || !value)
        return -1;
    return set_key(th, key, value) == 0 ? 0 : -1;
}

/* ------------------------------------------------------------ parser */

typedef struct th_parser {
    const char *s;
    int len, pos, line;
    char *err;
    int errsize;
} th_parser;

/* Write "line N: why" into the error buffer. Returns -1. */
static int perr(th_parser *p, const char *why)
{
    char buf[128];
    int n = 0, k;

    memcpy(buf, "line ", 5);
    n = 5;
    n += nt__fmt_int(buf + n, p->line);
    buf[n++] = ':';
    buf[n++] = ' ';
    k = (int)strlen(why);
    if (k > (int)sizeof(buf) - n - 1)
        k = (int)sizeof(buf) - n - 1;
    memcpy(buf + n, why, (size_t)k);
    n += k;
    buf[n] = 0;
    if (p->err && p->errsize > 0) {
        if (n >= p->errsize)
            n = p->errsize - 1;
        memcpy(p->err, buf, (size_t)n);
        p->err[n] = 0;
    }
    return -1;
}

/* Skip white space and comments. -1 on an open comment or a NUL byte. */
static int skip_ws(th_parser *p)
{
    int c;

    while (p->pos < p->len) {
        c = (unsigned char)p->s[p->pos];
        if (c == '\n') {
            p->line++;
            p->pos++;
        } else if (c == ' ' || c == '\t' || c == '\r' || c == '\f' || c == '\v') {
            p->pos++;
        } else if (c == '/' && p->pos + 1 < p->len && p->s[p->pos + 1] == '/') {
            while (p->pos < p->len && p->s[p->pos] != '\n')
                p->pos++;
        } else if (c == '/' && p->pos + 1 < p->len && p->s[p->pos + 1] == '*') {
            p->pos += 2;
            for (;;) {
                if (p->pos + 1 >= p->len) {
                    if (p->pos < p->len && p->s[p->pos] == '\n')
                        p->line++;      /* the last byte: count it for the error line */
                    return perr(p, "comment not closed");
                }
                if (p->s[p->pos] == '*' && p->s[p->pos + 1] == '/')
                    break;
                if (p->s[p->pos] == '\n')
                    p->line++;
                p->pos++;
            }
            p->pos += 2;
        } else if (c == 0) {
            return perr(p, "NUL byte");
        } else {
            return 0;
        }
    }
    return 0;
}

static int bare_char(int c)
{
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
           c == '_' || c == '$' || c == '+' || c == '-' || c == '.' || c == ':' || c == '#';
}

/* A bare word or a quoted string into out (TH_MAX_STR + 1 bytes). what: "key" or "value". */
static int read_string(th_parser *p, char *out, const char *what)
{
    int n = 0, c;

    if (p->pos >= p->len)
        return perr(p, "unexpected end of file");
    c = (unsigned char)p->s[p->pos];
    if (c == '"') {
        p->pos++;
        for (;;) {
            if (p->pos >= p->len)
                return perr(p, "string not closed");
            c = (unsigned char)p->s[p->pos++];
            if (c == '"')
                break;
            if (c == 0)
                return perr(p, "NUL byte");
            if (c == '\\') {
                if (p->pos >= p->len)
                    return perr(p, "string not closed");
                c = (unsigned char)p->s[p->pos++];
                if (c != '"' && c != '\\')
                    return perr(p, "bad escape (only \\\" and \\\\)");
            } else if (c == '\n') {
                p->line++;
            }
            if (n >= TH_MAX_STR)
                return perr(p, "string over 255 bytes");
            out[n++] = (char)c;
        }
    } else if (bare_char(c)) {
        while (p->pos < p->len && bare_char((unsigned char)p->s[p->pos])) {
            if (n >= TH_MAX_STR)
                return perr(p, "string over 255 bytes");
            out[n++] = p->s[p->pos++];
        }
    } else if (c == '{' || c == '(') {
        return perr(p, c == '{' ? "nested dictionary" : "array");
    } else {
        return perr(p, strcmp(what, "key") == 0 ? "expected a key" : "expected a value");
    }
    out[n] = 0;
    return 0;
}

static int expect(th_parser *p, int ch, const char *why)
{
    if (skip_ws(p) < 0)
        return -1;
    if (p->pos >= p->len)
        return perr(p, "unexpected end of file");
    if (p->s[p->pos] != ch)
        return perr(p, why);
    p->pos++;
    return 0;
}

int nt_theme_parse(nt_theme *th, const char *text, int len, char *err, int errsize)
{
    th_parser p;
    nt_theme tmp;
    char key[TH_MAX_STR + 1], value[TH_MAX_STR + 1], why[TH_MAX_STR + 40];
    int npairs = 0, vline, r;

    p.s = text;
    p.len = len;
    p.pos = 0;
    p.line = 1;
    p.err = err;
    p.errsize = errsize;
    if (err && errsize > 0)
        err[0] = 0;
    if (!th || !text || len < 0)
        return perr(&p, "no input");
    if (len > TH_MAX_LEN)
        return perr(&p, "file over 64 KB");
    tmp = *th;
    if (expect(&p, '{', "expected '{'") < 0)
        return -1;
    for (;;) {
        if (skip_ws(&p) < 0)
            return -1;
        if (p.pos >= p.len)
            return perr(&p, "unexpected end of file");
        if (p.s[p.pos] == '}') {
            p.pos++;
            break;
        }
        if (++npairs > TH_MAX_PAIRS)
            return perr(&p, "over 200 pairs");
        if (read_string(&p, key, "key") < 0 || expect(&p, '=', "expected '='") < 0 ||
            skip_ws(&p) < 0)
            return -1;
        vline = p.line;
        if (read_string(&p, value, "value") < 0)
            return -1;
        r = set_key(&tmp, key, value);
        if (r < 0) {
            /* r < 0 only for a known key, so the key is a short word */
            p.line = vline;
            memcpy(why, "bad value for ", 14);
            for (r = 0; key[r]; r++)    /* a loop: a memcpy here is __memcpy_chk on the Mac */
                why[14 + r] = key[r];
            why[14 + r] = 0;
            return perr(&p, why);
        }
        if (expect(&p, ';', "expected ';'") < 0)
            return -1;
    }
    if (skip_ws(&p) < 0)
        return -1;
    if (p.pos < p.len)
        return perr(&p, "text after '}'");
    *th = tmp;
    return 0;
}

/* ------------------------------------------------------------ format */

typedef struct th_out {
    char *buf;
    int size, n;
} th_out;

static void put(th_out *o, const char *s, int k)
{
    int i;

    for (i = 0; i < k; i++, o->n++)
        if (o->n < o->size)
            o->buf[o->n] = s[i];
}

static void puts_(th_out *o, const char *s)
{
    put(o, s, (int)strlen(s));
}

static void put_color(th_out *o, const char *key, unsigned int rgb)
{
    static const char hx[] = "0123456789ABCDEF";
    char c[8];
    int i;

    if (rgb == NT_THEME_NONE)
        return;
    c[0] = '#';
    for (i = 0; i < 6; i++)
        c[1 + i] = hx[(rgb >> (20 - 4 * i)) & 15];
    puts_(o, "    ");
    puts_(o, key);
    puts_(o, " = \"");
    put(o, c, 7);
    puts_(o, "\";\n");
}

int nt_theme_format(const nt_theme *th, char *buf, int size)
{
    th_out o;
    char key[8];
    const char *p;
    int i, k;

    o.buf = buf;
    o.size = size > 0 ? size : 0;
    o.n = 0;
    puts_(&o, "/* NeXTerm theme. Colours are #RRGGBB. */\n{\n    Name = \"");
    for (p = th->name; p < th->name + sizeof(th->name) && *p; p++) {
        if (*p == '"' || *p == '\\')
            put(&o, "\\", 1);
        put(&o, p, 1);
    }
    puts_(&o, "\";\n");
    put_color(&o, "Foreground", th->fg);
    put_color(&o, "Background", th->bg);
    put_color(&o, "Cursor", th->cursor);
    put_color(&o, "CursorText", th->cursor_text);
    if (th->selection == NT_THEME_NONE)
        puts_(&o, "    Selection = \"inverse\";\n");
    else
        put_color(&o, "Selection", th->selection);
    put_color(&o, "SelectionText", th->selection_text);
    for (i = 0; i < 16; i++) {
        memcpy(key, "Color", 5);
        k = 5 + nt__fmt_int(key + 5, i);
        key[k] = 0;
        put_color(&o, key, th->ansi[i]);
    }
    puts_(&o, "}\n");
    if (size > 0)
        buf[o.n < size ? o.n : size - 1] = 0;
    return o.n;
}

/* ------------------------------------------------------------ built-ins */

int nt_builtin_theme_count(void)
{
    return NT_BUILTIN_THEMES;
}

const char *nt_builtin_theme_text(int i, int *len)
{
    if (i < 0 || i >= NT_BUILTIN_THEMES) {
        if (len)
            *len = 0;
        return 0;
    }
    if (len)
        *len = nt_builtin_len[i];
    return nt_builtin_text[i];
}

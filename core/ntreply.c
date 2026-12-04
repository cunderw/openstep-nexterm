/*
 * ntreply.c: the reply queue, answers to queries, colours and OSC strings.
 */
#include <string.h>
#include "ntint.h"

#define HAS(t, m) (((t)->modes & NT_M(m)) != 0)

/* ------------------------------------------------------------ queue */

void nt__reply_bytes(nt_term *t, const char *s, int n)
{
    if (n <= 0 || t->nreply + n > NT_REPLY_MAX)
        return;     /* a full queue drops the whole reply, never a part */
    memcpy(t->reply + t->nreply, s, (size_t)n);
    t->nreply += n;
}

void nt__reply_str(nt_term *t, const char *s)
{
    nt__reply_bytes(t, s, (int)strlen(s));
}

int nt_reply(nt_term *t, char *buf, int size)
{
    int n = t->nreply < size ? t->nreply : size;

    if (n <= 0)
        return 0;
    memcpy(buf, t->reply, (size_t)n);
    memmove(t->reply, t->reply + n, (size_t)(t->nreply - n));
    t->nreply -= n;
    return n;
}

int nt_reply_pending(nt_term *t)
{
    return t->nreply;
}

void nt_focus(nt_term *t, int focused)
{
    if (HAS(t, NT_MODE_FOCUS))
        nt__reply_str(t, focused ? "\033[I" : "\033[O");
}

/* ------------------------------------------------------------ colours */

static const unsigned int base16[16] = {
    0x000000, 0xCD0000, 0x00CD00, 0xCDCD00, 0x0000EE, 0xCD00CD, 0x00CDCD, 0xE5E5E5,
    0x7F7F7F, 0xFF0000, 0x00FF00, 0xFFFF00, 0x5C5CFF, 0xFF00FF, 0x00FFFF, 0xFFFFFF
};

static unsigned int std_color(int i)
{
    static const unsigned int lv[6] = { 0x00, 0x5F, 0x87, 0xAF, 0xD7, 0xFF };
    unsigned int g;

    if (i < 16)
        return base16[i];
    if (i < 232) {
        i -= 16;
        return (lv[i / 36] << 16) | (lv[(i / 6) % 6] << 8) | lv[i % 6];
    }
    g = (unsigned int)(8 + (i - 232) * 10);
    return (g << 16) | (g << 8) | g;
}

void nt__default_palette(nt_term *t)
{
    int i;

    for (i = 0; i < 256; i++)
        t->palette[i] = t->theme_palette[i] = std_color(i);
    t->def_fg = t->theme_fg = 0xE5E5E5;
    t->def_bg = t->theme_bg = 0x000000;
    t->def_cursor = t->theme_cursor = 0xE5E5E5;
}

void nt_set_palette(nt_term *t, int index, unsigned int rgb)
{
    if (index >= 0 && index < 256) {
        t->palette[index] = t->theme_palette[index] = rgb & 0xFFFFFF;
        nt_mark_all_dirty(t);
    }
}

void nt_set_default_colors(nt_term *t, unsigned int fg, unsigned int bg, unsigned int cursor)
{
    t->def_fg = t->theme_fg = fg & 0xFFFFFF;
    t->def_bg = t->theme_bg = bg & 0xFFFFFF;
    t->def_cursor = t->theme_cursor = cursor & 0xFFFFFF;
    nt_mark_all_dirty(t);
}

void nt_theme_apply(nt_term *t, const nt_theme *th)
{
    int i;

    for (i = 0; i < 16; i++)
        t->palette[i] = t->theme_palette[i] = th->ansi[i] & 0xFFFFFF;
    t->def_fg = t->theme_fg = th->fg & 0xFFFFFF;
    t->def_bg = t->theme_bg = th->bg & 0xFFFFFF;
    t->def_cursor = t->theme_cursor = th->cursor & 0xFFFFFF;
    nt_mark_all_dirty(t);
}

unsigned int nt_rgb(nt_term *t, unsigned int color, int is_fg)
{
    if (NT_COLOR_IS_RGB(color))
        return color & 0xFFFFFF;
    if (NT_COLOR_IS_INDEX(color))
        return t->palette[color & 0xFF];
    return is_fg ? t->def_fg : t->def_bg;
}

unsigned int nt_cursor_rgb(nt_term *t)
{
    return t->def_cursor;
}

/* ------------------------------------------------------------ CSI queries */

static void reply_csi(nt_term *t, const char *lead, int a, int b, int nb, const char *tail)
{
    char buf[64];
    int n = 0;

    buf[n++] = 0x1B;
    buf[n++] = '[';
    while (*lead)
        buf[n++] = *lead++;
    n += nt__fmt_int(buf + n, a);
    if (nb) {
        buf[n++] = ';';
        n += nt__fmt_int(buf + n, b);
    }
    while (*tail)
        buf[n++] = *tail++;
    nt__reply_bytes(t, buf, n);
}

static int dec_mode_state(nt_term *t, int m)
{
    int bit = -1;

    switch (m) {
    case 1: bit = NT_MODE_APP_CURSOR; break;
    case 5: bit = NT_MODE_REVERSE; break;
    case 6: bit = NT_MODE_ORIGIN; break;
    case 7: bit = NT_MODE_AUTOWRAP; break;
    case 9: bit = NT_MODE_MOUSE_X10; break;
    case 12: return t->blink12 ? 1 : 2;
    case 25: bit = NT_MODE_CURSOR_VIS; break;
    case 47: case 1047: case 1049: bit = NT_MODE_ALT_SCREEN; break;
    case 1000: bit = NT_MODE_MOUSE_BUTTON; break;
    case 1002: bit = NT_MODE_MOUSE_DRAG; break;
    case 1003: bit = NT_MODE_MOUSE_ANY; break;
    case 1004: bit = NT_MODE_FOCUS; break;
    case 1005: bit = NT_MODE_MOUSE_UTF8; break;
    case 1006: bit = NT_MODE_MOUSE_SGR; break;
    case 2004: bit = NT_MODE_BRACKET_PASTE; break;
    case 2026: bit = NT_MODE_SYNC; break;
    default: return 0;
    }
    return HAS(t, bit) ? 1 : 2;
}

void nt__csi_query(nt_term *t, int final)
{
    int p0 = t->nparams > 0 ? t->params[0] : 0;
    int v, y;

    if (t->ninter == 1 && t->inter[0] == '$' && final == 'p') {
        /* DECRQM */
        if (t->priv == '?') {
            v = dec_mode_state(t, p0);
            reply_csi(t, "?", p0, v, 1, "$y");
        } else if (!t->priv) {
            if (p0 == 4)
                v = HAS(t, NT_MODE_INSERT) ? 1 : 2;
            else if (p0 == 20)
                v = HAS(t, NT_MODE_NEWLINE) ? 1 : 2;
            else
                v = 0;
            reply_csi(t, "", p0, v, 1, "$y");
        }
        return;
    }
    if (t->ninter)
        return;
    switch (final) {
    case 'c':
        if (t->priv == '>') {
            if (p0 == 0)
                nt__reply_str(t, "\033[>0;95;0c");
        } else if (!t->priv && p0 == 0) {
            nt__reply_str(t, "\033[?62;22c");
        }
        break;
    case 'q':
        if (t->priv == '>' && p0 == 0)
            nt__reply_str(t, "\033P>|NeXTerm(" NT_VERSION ")\033\\");
        break;
    case 'n':
        y = t->cy;
        if (HAS(t, NT_MODE_ORIGIN))
            y -= t->top;
        if (t->priv == '?') {
            if (p0 == 6) {
                char tail[8];
                tail[0] = ';';
                tail[1] = '1';
                tail[2] = 'R';
                tail[3] = 0;
                reply_csi(t, "?", y + 1, t->cx + 1, 1, tail);
            }
        } else if (!t->priv) {
            if (p0 == 5)
                nt__reply_str(t, "\033[0n");
            else if (p0 == 6)
                reply_csi(t, "", y + 1, t->cx + 1, 1, "R");
        }
        break;
    case 't':
        if (t->priv)
            break;
        if (p0 == 18) {
            char buf[48];
            int n = 0;
            buf[n++] = 0x1B;
            buf[n++] = '[';
            buf[n++] = '8';
            buf[n++] = ';';
            n += nt__fmt_int(buf + n, t->rows);
            buf[n++] = ';';
            n += nt__fmt_int(buf + n, t->cols);
            buf[n++] = 't';
            nt__reply_bytes(t, buf, n);
        } else if (p0 == 22) {
            v = t->nparams > 1 ? t->params[1] : 0;
            if (v == 0 || v == 2) {
                if (t->ntitle_stack == NT_TITLE_STACK) {
                    memmove(t->title_stack[0], t->title_stack[1],
                            (size_t)(NT_TITLE_STACK - 1) * NT_TITLE_MAX);
                    t->ntitle_stack--;
                }
                memcpy(t->title_stack[t->ntitle_stack++], t->title, NT_TITLE_MAX);
            }
        } else if (p0 == 23) {
            v = t->nparams > 1 ? t->params[1] : 0;
            if ((v == 0 || v == 2) && t->ntitle_stack > 0) {
                memcpy(t->title, t->title_stack[--t->ntitle_stack], NT_TITLE_MAX);
                t->events |= NT_EV_TITLE;
            }
        }
        break;
    default:
        break;
    }
}

/* ------------------------------------------------------------ OSC */

static int hexval(int c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

/* One channel of 1..4 hex digits, scaled to 8 bits. Returns the digit count or 0. */
static int hexchan(const char *s, int len, unsigned int *v)
{
    int i, d;
    unsigned int x = 0, max;

    if (len < 1 || len > 4)
        return 0;
    for (i = 0; i < len; i++) {
        d = hexval((unsigned char)s[i]);
        if (d < 0)
            return 0;
        x = x * 16 + (unsigned int)d;
    }
    max = (1U << (4 * len)) - 1;
    *v = (x * 255 + max / 2) / max;
    return len;
}

/* Parse "rgb:R/G/B" or "#RGB", "#RRGGBB", "#RRRRGGGGBBBB". Returns 1 on success. */
static int parse_color(const char *s, int len, unsigned int *rgb)
{
    unsigned int r, g, b;
    int i, a, k, start[3], n[3];

    if (len > 4 && memcmp(s, "rgb:", 4) == 0) {
        k = 0;
        a = 4;
        for (i = 4; i <= len && k < 3; i++) {
            if (i == len || s[i] == '/') {
                start[k] = a;
                n[k] = i - a;
                k++;
                a = i + 1;
            }
        }
        if (k != 3 || a <= len)
            return 0;
        if (!hexchan(s + start[0], n[0], &r) || !hexchan(s + start[1], n[1], &g) ||
            !hexchan(s + start[2], n[2], &b))
            return 0;
        *rgb = (r << 16) | (g << 8) | b;
        return 1;
    }
    if (len > 1 && s[0] == '#' && (len - 1) % 3 == 0 && (len - 1) / 3 <= 4) {
        k = (len - 1) / 3;
        if (!hexchan(s + 1, k, &r) || !hexchan(s + 1 + k, k, &g) || !hexchan(s + 1 + 2 * k, k, &b))
            return 0;
        *rgb = (r << 16) | (g << 8) | b;
        return 1;
    }
    return 0;
}

static void reply_color(nt_term *t, const char *prefix, unsigned int rgb, int bel)
{
    static const char hx[] = "0123456789abcdef";
    char buf[96];
    int n = 0, c, v;

    buf[n++] = 0x1B;
    buf[n++] = ']';
    while (*prefix)
        buf[n++] = *prefix++;
    memcpy(buf + n, "rgb:", 4);
    n += 4;
    for (c = 0; c < 3; c++) {
        v = (int)((rgb >> (16 - 8 * c)) & 0xFF);
        buf[n++] = hx[v >> 4];
        buf[n++] = hx[v & 15];
        buf[n++] = hx[v >> 4];
        buf[n++] = hx[v & 15];
        if (c < 2)
            buf[n++] = '/';
    }
    if (bel) {
        buf[n++] = 0x07;
    } else {
        buf[n++] = 0x1B;
        buf[n++] = '\\';
    }
    nt__reply_bytes(t, buf, n);
}

/*
 * Copy text into dst (size NT_TITLE_MAX) as valid UTF-8, without control characters,
 * cut on a character boundary. Invalid UTF-8 becomes U+FFFD, as in the screen decoder
 * (ntparse.c ground_byte): a bad lead byte, a cut sequence, an overlong form, a surrogate.
 */
static void set_text(char *dst, const char *s)
{
    const unsigned char *p = (const unsigned char *)s;
    unsigned int c, cp, min;
    int n = 0, need, l;
    char u[4];

    while (*p) {
        c = *p++;
        if (c < 0x20 || c == 0x7F)
            continue;
        need = 0;
        min = 0;
        cp = c;
        if (c >= 0x80) {
            if ((c & 0xE0) == 0xC0) {
                need = 1; cp = c & 0x1F; min = 0x80;
            } else if ((c & 0xF0) == 0xE0) {
                need = 2; cp = c & 0x0F; min = 0x800;
            } else if ((c & 0xF8) == 0xF0) {
                need = 3; cp = c & 0x07; min = 0x10000;
            } else {
                cp = 0xFFFD;
            }
            while (need > 0 && (*p & 0xC0) == 0x80) {
                cp = (cp << 6) | (unsigned int)(*p++ & 0x3F);
                need--;
            }
            if (need > 0 || cp < min || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF))
                cp = 0xFFFD;
        }
        l = nt_utf8_encode(cp, u);
        if (n + l >= NT_TITLE_MAX)
            break;
        memcpy(dst + n, u, (size_t)l);
        n += l;
    }
    dst[n] = 0;
}

static void osc_dyncolor(nt_term *t, int num, char *s, int bel)
{
    /* OSC 10;spec;spec... : each spec goes to 10, 11, 12 in turn. */
    char *e;
    unsigned int rgb;
    char prefix[8];
    int len;

    while (*s && num <= 12) {
        e = strchr(s, ';');
        len = e ? (int)(e - s) : (int)strlen(s);
        if (len == 1 && s[0] == '?') {
            prefix[0] = '1';
            prefix[1] = (char)('0' + (num - 10));
            prefix[2] = ';';
            prefix[3] = 0;
            reply_color(t, prefix, num == 10 ? t->def_fg : num == 11 ? t->def_bg : t->def_cursor, bel);
        } else if (parse_color(s, len, &rgb)) {
            if (num == 10) t->def_fg = rgb;
            else if (num == 11) t->def_bg = rgb;
            else t->def_cursor = rgb;
            t->events |= NT_EV_COLORS;
            nt_mark_all_dirty(t);
        }
        if (!e)
            break;
        s = e + 1;
        num++;
    }
}

static void osc_palette(nt_term *t, char *s, int bel)
{
    char *e;
    int idx, len, n;
    unsigned int rgb;
    char prefix[16];

    while (*s) {
        idx = 0;
        n = 0;
        while (*s >= '0' && *s <= '9' && n < 4) {
            idx = idx * 10 + (*s++ - '0');
            n++;
        }
        if (n == 0 || *s != ';')
            return;
        s++;
        e = strchr(s, ';');
        len = e ? (int)(e - s) : (int)strlen(s);
        if (idx < 256) {
            if (len == 1 && s[0] == '?') {
                n = 0;
                prefix[n++] = '4';
                prefix[n++] = ';';
                n += nt__fmt_int(prefix + n, idx);
                prefix[n++] = ';';
                prefix[n] = 0;
                reply_color(t, prefix, t->palette[idx], bel);
            } else if (parse_color(s, len, &rgb)) {
                t->palette[idx] = rgb;
                t->events |= NT_EV_COLORS;
                nt_mark_all_dirty(t);
            }
        }
        if (!e)
            return;
        s = e + 1;
    }
}

void nt__osc(nt_term *t, int bel)
{
    char *s = t->str;
    int num = 0, n = 0, i;

    while (*s >= '0' && *s <= '9' && n < 6) {
        num = num * 10 + (*s++ - '0');
        n++;
    }
    if (n == 0)
        return;
    if (*s == ';')
        s++;
    else if (*s)
        return;
    switch (num) {
    case 0: case 2:
        set_text(t->title, s);
        t->events |= NT_EV_TITLE;
        break;
    case 4:
        osc_palette(t, s, bel);
        break;
    case 9:
        set_text(t->notify, s);
        t->events |= NT_EV_NOTIFY;
        break;
    case 10: case 11: case 12:
        osc_dyncolor(t, num, s, bel);
        break;
    case 104:
        if (!*s) {
            memcpy(t->palette, t->theme_palette, sizeof(t->palette));
        } else {
            while (*s) {
                i = 0;
                n = 0;
                while (*s >= '0' && *s <= '9' && n < 4) {
                    i = i * 10 + (*s++ - '0');
                    n++;
                }
                if (n > 0 && i < 256)
                    t->palette[i] = t->theme_palette[i];
                if (*s != ';')
                    break;
                s++;
            }
        }
        t->events |= NT_EV_COLORS;
        nt_mark_all_dirty(t);
        break;
    case 110: case 111: case 112:
        if (num == 110) t->def_fg = t->theme_fg;
        else if (num == 111) t->def_bg = t->theme_bg;
        else t->def_cursor = t->theme_cursor;
        t->events |= NT_EV_COLORS;
        nt_mark_all_dirty(t);
        break;
    default:
        break;  /* 1 (icon), 7, 8, 52, 133 and others: ignore */
    }
}

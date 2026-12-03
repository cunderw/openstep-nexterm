/*
 * ntstub.c: a small stand-in for the NeXTerm core (core/nt.h), for front-end
 * work before the real core lands. DELETE THIS FILE AT INTEGRATION (M1.4).
 *
 * It covers what bash, cat and the GUI tests need: UTF-8 text, C0 controls,
 * cursor moves, erase, insert and delete, SGR (16, 256, truecolor), scroll
 * regions with scroll tracking, the alternate screen, OSC 0/2 titles, DA1,
 * DSR, the key encoder and the dump. It has no scrollback and a crude width
 * table. C89.
 */
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include "nt.h"

#define MAXP 16

struct nt_term {
    int cols, rows;
    nt_cell *scr[2];
    unsigned char *wrapped[2];
    int alt;
    int cx, cy, pend;
    int sx, sy;                     /* DECSC */
    int top, bot;
    nt_cell pen;
    unsigned char *dirty;
    int dcx, dcy, dvis, dshape;     /* cursor as drawn */
    int scroll_n, scroll_top, scroll_bot, scroll_bad;
    int modes[19];
    int shape, blink;
    unsigned int events;
    char title[256], notify[256];
    unsigned int pal[256], dfg, dbg, dcur;
    char reply[512];
    int nreply;
    /* parser */
    int st;                         /* 0 ground 1 esc 2 csi 3 osc 4 osc-esc 5 skip-str 6 skip-esc 7 esc-int */
    int par[MAXP], npar, priv, inter;
    char osc[256];
    int nosc;
    unsigned int u8;
    int u8n;
    int history;
};

static nt_cell blank(nt_term *t)
{
    nt_cell c;
    c.ch = 0; c.fg = NT_COLOR_DEFAULT; c.bg = t->pen.bg; c.attr = 0; c.width = 1; c.spare = 0;
    return c;
}

static nt_cell *cell(nt_term *t, int x, int y) { return &t->scr[t->alt][y * t->cols + x]; }

static void dirty_row(nt_term *t, int y) { if (y >= 0 && y < t->rows) t->dirty[y] = 1; }

static void clear_cells(nt_term *t, int y, int x0, int x1)
{
    nt_cell b = blank(t);
    int x;
    for (x = x0; x < x1; x++) *cell(t, x, y) = b;
    dirty_row(t, y);
}

void nt_mark_all_dirty(nt_term *t) { memset(t->dirty, 1, t->rows); }

static void put_reply(nt_term *t, const char *s)
{
    int n = strlen(s);
    if (t->nreply + n > (int)sizeof(t->reply)) return;
    memcpy(t->reply + t->nreply, s, n);
    t->nreply += n;
}

static void default_palette(nt_term *t)
{
    static const unsigned int base[16] = {
        0x000000, 0xcd0000, 0x00cd00, 0xcdcd00, 0x0000ee, 0xcd00cd, 0x00cdcd, 0xe5e5e5,
        0x7f7f7f, 0xff0000, 0x00ff00, 0xffff00, 0x5c5cff, 0xff00ff, 0x00ffff, 0xffffff };
    static const int lv[6] = { 0, 95, 135, 175, 215, 255 };
    int i;
    for (i = 0; i < 16; i++) t->pal[i] = base[i];
    for (i = 16; i < 232; i++) {
        int n = i - 16;
        t->pal[i] = (lv[n / 36] << 16) | (lv[(n / 6) % 6] << 8) | lv[n % 6];
    }
    for (i = 232; i < 256; i++) { int g = 8 + 10 * (i - 232); t->pal[i] = (g << 16) | (g << 8) | g; }
    t->dfg = 0xE5E5E5; t->dbg = 0; t->dcur = 0xE5E5E5;
}

static void reset_state(nt_term *t)
{
    int s, i;
    t->pen.fg = NT_COLOR_DEFAULT; t->pen.bg = NT_COLOR_DEFAULT; t->pen.attr = 0;
    t->pen.width = 1; t->pen.ch = 0; t->pen.spare = 0;
    for (s = 0; s < 2; s++) {
        nt_cell b = blank(t);
        for (i = 0; i < t->cols * t->rows; i++) t->scr[s][i] = b;
        memset(t->wrapped[s], 0, t->rows);
    }
    memset(t->modes, 0, sizeof(t->modes));
    t->modes[NT_MODE_AUTOWRAP] = 1;
    t->modes[NT_MODE_CURSOR_VIS] = 1;
    t->alt = 0; t->cx = t->cy = t->pend = 0; t->sx = t->sy = 0;
    t->top = 0; t->bot = t->rows - 1;
    t->shape = NT_CURSOR_BLOCK; t->blink = 0;
    t->title[0] = 0; t->notify[0] = 0;
    t->st = 0; t->u8n = 0;
    t->scroll_n = 0; t->scroll_bad = 0;
    nt_mark_all_dirty(t);
}

static int alloc_bufs(nt_term *t, int cols, int rows, nt_cell **s0, nt_cell **s1,
                      unsigned char **w0, unsigned char **w1, unsigned char **d)
{
    *s0 = (nt_cell *)malloc(sizeof(nt_cell) * cols * rows);
    *s1 = (nt_cell *)malloc(sizeof(nt_cell) * cols * rows);
    *w0 = (unsigned char *)calloc(rows, 1);
    *w1 = (unsigned char *)calloc(rows, 1);
    *d = (unsigned char *)calloc(rows, 1);
    if (*s0 && *s1 && *w0 && *w1 && *d) return 0;
    free(*s0); free(*s1); free(*w0); free(*w1); free(*d);
    return -1;
}

nt_term *nt_new(int cols, int rows)
{
    nt_term *t = (nt_term *)calloc(1, sizeof(nt_term));
    if (!t) return 0;
    t->cols = cols; t->rows = rows;
    if (alloc_bufs(t, cols, rows, &t->scr[0], &t->scr[1], &t->wrapped[0], &t->wrapped[1], &t->dirty)) {
        free(t);
        return 0;
    }
    default_palette(t);
    t->history = 1000;
    t->dcx = t->dcy = -1;
    reset_state(t);
    return t;
}

void nt_free(nt_term *t)
{
    if (!t) return;
    free(t->scr[0]); free(t->scr[1]); free(t->wrapped[0]); free(t->wrapped[1]); free(t->dirty);
    free(t);
}

int nt_resize(nt_term *t, int cols, int rows)
{
    nt_cell *n[2];
    unsigned char *w[2], *d;
    int s, x, y, shift;
    if (cols < 1 || rows < 1) return -1;
    if (alloc_bufs(t, cols, rows, &n[0], &n[1], &w[0], &w[1], &d)) return -1;
    for (s = 0; s < 2; s++) {
        nt_cell b = blank(t);
        shift = (s == 0 && t->cy >= rows) ? t->cy - rows + 1 : 0;
        for (y = 0; y < rows; y++)
            for (x = 0; x < cols; x++)
                n[s][y * cols + x] = (y + shift < t->rows && x < t->cols)
                    ? t->scr[s][(y + shift) * t->cols + x] : b;
        free(t->scr[s]); free(t->wrapped[s]);
        t->scr[s] = n[s]; t->wrapped[s] = w[s];
        if (s == t->alt) t->cy -= shift;
    }
    free(t->dirty); t->dirty = d;
    t->cols = cols; t->rows = rows;
    if (t->cx >= cols) t->cx = cols - 1;
    if (t->cy >= rows) t->cy = rows - 1;
    if (t->cy < 0) t->cy = 0;
    t->pend = 0;
    t->top = 0; t->bot = rows - 1;
    t->scroll_n = 0; t->scroll_bad = 0;
    nt_mark_all_dirty(t);
    return 0;
}

int nt_cols(nt_term *t) { return t->cols; }
int nt_rows(nt_term *t) { return t->rows; }
void nt_reset(nt_term *t) { reset_state(t); }

/* --------------------------------------------------------------- screen ops */

static void note_scroll(nt_term *t, int top, int bot, int n)
{
    int y;
    if (t->scroll_bad) return;
    if (t->scroll_n != 0 && (top != t->scroll_top || bot != t->scroll_bot ||
                             (n > 0) != (t->scroll_n > 0))) {
        t->scroll_bad = 1; nt_mark_all_dirty(t); return;
    }
    t->scroll_top = top; t->scroll_bot = bot; t->scroll_n += n;
    if (t->scroll_n >= bot - top + 1 || -t->scroll_n >= bot - top + 1) {
        t->scroll_bad = 1; nt_mark_all_dirty(t); return;
    }
    /* move dirty flags with the content */
    if (n > 0) {
        for (y = top; y <= bot - n; y++) t->dirty[y] = t->dirty[y + n];
        for (; y <= bot; y++) t->dirty[y] = 1;
    } else {
        for (y = bot; y >= top - n; y--) t->dirty[y] = t->dirty[y + n];
        for (; y >= top; y--) t->dirty[y] = 1;
    }
    /* the drawn cursor moved with the pixels: its old row must be redrawn */
    if (t->dcy >= top && t->dcy <= bot) {
        int ny = t->dcy - n;
        if (ny >= top && ny <= bot) t->dirty[ny] = 1;
    }
}

static void scroll_up(nt_term *t, int top, int bot, int n)
{
    nt_cell *s = t->scr[t->alt];
    int y;
    if (n > bot - top + 1) n = bot - top + 1;
    if (n <= 0) return;
    memmove(s + top * t->cols, s + (top + n) * t->cols, sizeof(nt_cell) * t->cols * (bot - top + 1 - n));
    memmove(t->wrapped[t->alt] + top, t->wrapped[t->alt] + top + n, bot - top + 1 - n);
    note_scroll(t, top, bot, n);
    for (y = bot - n + 1; y <= bot; y++) { clear_cells(t, y, 0, t->cols); t->wrapped[t->alt][y] = 0; }
}

static void scroll_down(nt_term *t, int top, int bot, int n)
{
    nt_cell *s = t->scr[t->alt];
    int y;
    if (n > bot - top + 1) n = bot - top + 1;
    if (n <= 0) return;
    memmove(s + (top + n) * t->cols, s + top * t->cols, sizeof(nt_cell) * t->cols * (bot - top + 1 - n));
    memmove(t->wrapped[t->alt] + top + n, t->wrapped[t->alt] + top, bot - top + 1 - n);
    note_scroll(t, top, bot, -n);
    for (y = top; y < top + n; y++) { clear_cells(t, y, 0, t->cols); t->wrapped[t->alt][y] = 0; }
}

static void linefeed(nt_term *t)
{
    t->pend = 0;
    if (t->cy == t->bot) scroll_up(t, t->top, t->bot, 1);
    else if (t->cy < t->rows - 1) t->cy++;
}

static void put_char(nt_term *t, unsigned int cp)
{
    int w = nt_wcwidth(cp);
    nt_cell c;
    if (w <= 0) return;                     /* no combining support in the stub */
    if (t->pend && t->modes[NT_MODE_AUTOWRAP]) {
        t->wrapped[t->alt][t->cy] = 1;
        t->cx = 0;
        linefeed(t);
    }
    t->pend = 0;
    if (w == 2 && t->cx == t->cols - 1) {
        clear_cells(t, t->cy, t->cx, t->cols);
        if (t->modes[NT_MODE_AUTOWRAP]) { t->wrapped[t->alt][t->cy] = 1; t->cx = 0; linefeed(t); }
        else return;
    }
    c = t->pen; c.ch = cp; c.width = (unsigned char)w;
    *cell(t, t->cx, t->cy) = c;
    if (w == 2) { c.ch = 0; c.width = 0; *cell(t, t->cx + 1, t->cy) = c; }
    dirty_row(t, t->cy);
    if (t->cx + w >= t->cols) { t->cx = t->cols - 1; t->pend = 1; }
    else t->cx += w;
}

static void erase_display(nt_term *t, int mode)
{
    int y;
    if (mode == 0) {
        clear_cells(t, t->cy, t->cx, t->cols);
        for (y = t->cy + 1; y < t->rows; y++) clear_cells(t, y, 0, t->cols);
    } else if (mode == 1) {
        for (y = 0; y < t->cy; y++) clear_cells(t, y, 0, t->cols);
        clear_cells(t, t->cy, 0, t->cx + 1);
    } else if (mode == 2) {
        for (y = 0; y < t->rows; y++) clear_cells(t, y, 0, t->cols);
    }
}

static void erase_line(nt_term *t, int mode)
{
    if (mode == 0) clear_cells(t, t->cy, t->cx, t->cols);
    else if (mode == 1) clear_cells(t, t->cy, 0, t->cx + 1);
    else clear_cells(t, t->cy, 0, t->cols);
}

static void move_to(nt_term *t, int x, int y)
{
    int lo = 0, hi = t->rows - 1;
    if (t->modes[NT_MODE_ORIGIN]) { y += t->top; lo = t->top; hi = t->bot; }
    if (x < 0) x = 0;
    if (x >= t->cols) x = t->cols - 1;
    if (y < lo) y = lo;
    if (y > hi) y = hi;
    t->cx = x; t->cy = y; t->pend = 0;
}

static void set_alt(nt_term *t, int on, int save)
{
    if (on == t->alt) return;
    if (on && save) { t->sx = t->cx; t->sy = t->cy; }
    t->alt = on;
    if (on) erase_display(t, 2);
    if (!on && save) { t->cx = t->sx; t->cy = t->sy; t->pend = 0; }
    t->modes[NT_MODE_ALT_SCREEN] = on;
    t->events |= NT_EV_MODES;
    t->scroll_bad = 1;
    nt_mark_all_dirty(t);
}

static int mode_index(int priv, int n)
{
    if (!priv) {
        if (n == 4) return NT_MODE_INSERT;
        if (n == 20) return NT_MODE_NEWLINE;
        return 0;
    }
    switch (n) {
    case 1: return NT_MODE_APP_CURSOR;
    case 5: return NT_MODE_REVERSE;
    case 6: return NT_MODE_ORIGIN;
    case 7: return NT_MODE_AUTOWRAP;
    case 9: return NT_MODE_MOUSE_X10;
    case 25: return NT_MODE_CURSOR_VIS;
    case 66: return NT_MODE_APP_KEYPAD;
    case 1000: return NT_MODE_MOUSE_BUTTON;
    case 1002: return NT_MODE_MOUSE_DRAG;
    case 1003: return NT_MODE_MOUSE_ANY;
    case 1004: return NT_MODE_FOCUS;
    case 1005: return NT_MODE_MOUSE_UTF8;
    case 1006: return NT_MODE_MOUSE_SGR;
    case 2004: return NT_MODE_BRACKET_PASTE;
    case 2026: return NT_MODE_SYNC;
    }
    return 0;
}

static void set_mode(nt_term *t, int priv, int n, int on)
{
    int m;
    if (priv && (n == 47 || n == 1047)) { set_alt(t, on, 0); return; }
    if (priv && n == 1049) { set_alt(t, on, 1); return; }
    if (priv && n == 1048) {
        if (on) { t->sx = t->cx; t->sy = t->cy; } else { t->cx = t->sx; t->cy = t->sy; }
        return;
    }
    if (priv && n == 12) { t->blink = on; return; }
    m = mode_index(priv, n);
    if (!m) return;
    t->modes[m] = on;
    t->events |= NT_EV_MODES;
    if (m == NT_MODE_ORIGIN) move_to(t, 0, 0);
    if (m == NT_MODE_REVERSE) nt_mark_all_dirty(t);
}

static int param(nt_term *t, int i, int def)
{
    return (i < t->npar && t->par[i] > 0) ? t->par[i] : def;
}

static void sgr(nt_term *t)
{
    int i, p;
    if (t->npar == 0) { t->npar = 1; t->par[0] = 0; }
    for (i = 0; i < t->npar; i++) {
        p = t->par[i];
        if (p == 0) { t->pen.attr = 0; t->pen.fg = t->pen.bg = NT_COLOR_DEFAULT; }
        else if (p == 1) t->pen.attr |= NT_ATTR_BOLD;
        else if (p == 2) t->pen.attr |= NT_ATTR_FAINT;
        else if (p == 3) t->pen.attr |= NT_ATTR_ITALIC;
        else if (p == 4) t->pen.attr |= NT_ATTR_UNDERLINE;
        else if (p == 5 || p == 6) t->pen.attr |= NT_ATTR_BLINK;
        else if (p == 7) t->pen.attr |= NT_ATTR_INVERSE;
        else if (p == 8) t->pen.attr |= NT_ATTR_INVISIBLE;
        else if (p == 9) t->pen.attr |= NT_ATTR_STRIKE;
        else if (p == 21) t->pen.attr |= NT_ATTR_DUNDERLINE;
        else if (p == 22) t->pen.attr &= ~(NT_ATTR_BOLD | NT_ATTR_FAINT);
        else if (p == 23) t->pen.attr &= ~NT_ATTR_ITALIC;
        else if (p == 24) t->pen.attr &= ~(NT_ATTR_UNDERLINE | NT_ATTR_DUNDERLINE);
        else if (p == 25) t->pen.attr &= ~NT_ATTR_BLINK;
        else if (p == 27) t->pen.attr &= ~NT_ATTR_INVERSE;
        else if (p == 28) t->pen.attr &= ~NT_ATTR_INVISIBLE;
        else if (p == 29) t->pen.attr &= ~NT_ATTR_STRIKE;
        else if (p >= 30 && p <= 37) t->pen.fg = NT_COLOR_INDEX(p - 30);
        else if (p == 39) t->pen.fg = NT_COLOR_DEFAULT;
        else if (p >= 40 && p <= 47) t->pen.bg = NT_COLOR_INDEX(p - 40);
        else if (p == 49) t->pen.bg = NT_COLOR_DEFAULT;
        else if (p >= 90 && p <= 97) t->pen.fg = NT_COLOR_INDEX(p - 90 + 8);
        else if (p >= 100 && p <= 107) t->pen.bg = NT_COLOR_INDEX(p - 100 + 8);
        else if (p == 38 || p == 48) {
            unsigned int c;
            if (i + 2 < t->npar && t->par[i + 1] == 5) { c = NT_COLOR_INDEX(t->par[i + 2]); i += 2; }
            else if (i + 4 < t->npar && t->par[i + 1] == 2) {
                c = NT_COLOR_RGB(t->par[i + 2], t->par[i + 3], t->par[i + 4]); i += 4;
            } else return;
            if (p == 38) t->pen.fg = c; else t->pen.bg = c;
        }
    }
}

static void csi(nt_term *t, int fin)
{
    int n = param(t, 0, 1), i, y;
    char buf[64];
    if (t->priv == '>' ) {
        if (fin == 'c') put_reply(t, "\033[>0;95;0c");
        else if (fin == 'q') put_reply(t, "\033P>|NeXTerm-stub(0.0)\033\\");
        return;
    }
    if (t->inter == ' ' && fin == 'q') {
        int s = param(t, 0, 1);
        t->shape = s <= 2 ? NT_CURSOR_BLOCK : s <= 4 ? NT_CURSOR_UNDERLINE : NT_CURSOR_BAR;
        t->blink = (s == 0 || s % 2 == 1);
        dirty_row(t, t->cy);
        return;
    }
    if (t->inter) return;
    if (t->priv == '?' && fin != 'h' && fin != 'l') return;
    switch (fin) {
    case '@':
        if (n > t->cols - t->cx) n = t->cols - t->cx;
        memmove(cell(t, t->cx + n, t->cy), cell(t, t->cx, t->cy), sizeof(nt_cell) * (t->cols - t->cx - n));
        clear_cells(t, t->cy, t->cx, t->cx + n);
        break;
    case 'A': t->cy = t->cy - n < t->top && t->cy >= t->top ? t->top : (t->cy - n < 0 ? 0 : t->cy - n); t->pend = 0; break;
    case 'B': case 'e': t->cy = t->cy + n > t->bot && t->cy <= t->bot ? t->bot : (t->cy + n >= t->rows ? t->rows - 1 : t->cy + n); t->pend = 0; break;
    case 'C': case 'a': t->cx = t->cx + n >= t->cols ? t->cols - 1 : t->cx + n; t->pend = 0; break;
    case 'D': t->cx = t->cx - n < 0 ? 0 : t->cx - n; t->pend = 0; break;
    case 'E': t->cx = 0; t->cy = t->cy + n >= t->rows ? t->rows - 1 : t->cy + n; t->pend = 0; break;
    case 'F': t->cx = 0; t->cy = t->cy - n < 0 ? 0 : t->cy - n; t->pend = 0; break;
    case 'G': case '`': t->cx = n - 1 >= t->cols ? t->cols - 1 : n - 1; t->pend = 0; break;
    case 'H': case 'f': move_to(t, param(t, 1, 1) - 1, n - 1); break;
    case 'd': y = t->cx; move_to(t, y, n - 1); break;
    case 'J': erase_display(t, t->npar ? t->par[0] : 0); break;
    case 'K': erase_line(t, t->npar ? t->par[0] : 0); break;
    case 'L':
        if (t->cy >= t->top && t->cy <= t->bot) scroll_down(t, t->cy, t->bot, n);
        t->cx = 0; break;
    case 'M':
        if (t->cy >= t->top && t->cy <= t->bot) scroll_up(t, t->cy, t->bot, n);
        t->cx = 0; break;
    case 'P':
        if (n > t->cols - t->cx) n = t->cols - t->cx;
        memmove(cell(t, t->cx, t->cy), cell(t, t->cx + n, t->cy), sizeof(nt_cell) * (t->cols - t->cx - n));
        clear_cells(t, t->cy, t->cols - n, t->cols);
        break;
    case 'S': scroll_up(t, t->top, t->bot, n); break;
    case 'T': scroll_down(t, t->top, t->bot, n); break;
    case 'X': clear_cells(t, t->cy, t->cx, t->cx + n > t->cols ? t->cols : t->cx + n); break;
    case 'b': break;
    case 'c': put_reply(t, "\033[?62;22c"); break;
    case 'h': case 'l':
        for (i = 0; i < t->npar; i++) set_mode(t, t->priv == '?', t->par[i], fin == 'h');
        break;
    case 'm': sgr(t); break;
    case 'n':
        if (t->npar && t->par[0] == 5) put_reply(t, "\033[0n");
        else if (t->npar && t->par[0] == 6) {
            int ry = t->modes[NT_MODE_ORIGIN] ? t->cy - t->top : t->cy;
            sprintf(buf, "\033[%d;%dR", ry + 1, t->cx + 1);
            put_reply(t, buf);
        }
        break;
    case 'r': {
        int a = param(t, 0, 1) - 1, b = param(t, 1, t->rows) - 1;
        if (b >= t->rows) b = t->rows - 1;
        if (a < b) { t->top = a; t->bot = b; move_to(t, 0, 0); }
        break;
    }
    case 's': t->sx = t->cx; t->sy = t->cy; break;
    case 'u': t->cx = t->sx; t->cy = t->sy; t->pend = 0; break;
    }
}

static void osc_end(nt_term *t)
{
    int n = 0, i = 0;
    t->osc[t->nosc] = 0;
    while (t->osc[i] >= '0' && t->osc[i] <= '9') n = n * 10 + t->osc[i++] - '0';
    if (t->osc[i] != ';') return;
    i++;
    if (n == 0 || n == 2) {
        strncpy(t->title, t->osc + i, sizeof(t->title) - 1);
        t->title[sizeof(t->title) - 1] = 0;
        t->events |= NT_EV_TITLE;
    } else if (n == 9) {
        strncpy(t->notify, t->osc + i, sizeof(t->notify) - 1);
        t->notify[sizeof(t->notify) - 1] = 0;
        t->events |= NT_EV_NOTIFY;
    }
}

static void esc(nt_term *t, int c)
{
    switch (c) {
    case '7': t->sx = t->cx; t->sy = t->cy; break;
    case '8': t->cx = t->sx; t->cy = t->sy; t->pend = 0; break;
    case 'D': linefeed(t); break;
    case 'E': t->cx = 0; linefeed(t); break;
    case 'M':
        t->pend = 0;
        if (t->cy == t->top) scroll_down(t, t->top, t->bot, 1);
        else if (t->cy > 0) t->cy--;
        break;
    case 'c': reset_state(t); break;
    case '=': t->modes[NT_MODE_APP_KEYPAD] = 1; break;
    case '>': t->modes[NT_MODE_APP_KEYPAD] = 0; break;
    }
}

static void control(nt_term *t, int c)
{
    switch (c) {
    case 7: t->events |= NT_EV_BELL; break;
    case 8: if (t->cx > 0) t->cx--; t->pend = 0; break;
    case 9: t->cx = (t->cx / 8 + 1) * 8; if (t->cx >= t->cols) t->cx = t->cols - 1; t->pend = 0; break;
    case 10: case 11: case 12: linefeed(t); if (t->modes[NT_MODE_NEWLINE]) t->cx = 0; break;
    case 13: t->cx = 0; t->pend = 0; break;
    }
}

static void byte(nt_term *t, unsigned char b)
{
    if (t->st == 3 || t->st == 4) {                 /* OSC string */
        if (b == 7) { osc_end(t); t->st = 0; return; }
        if (t->st == 4) { t->st = 0; if (b == '\\') osc_end(t); return; }
        if (b == 27) { t->st = 4; return; }
        if (t->nosc < (int)sizeof(t->osc) - 1) t->osc[t->nosc++] = b;
        return;
    }
    if (t->st == 5 || t->st == 6) {                 /* DCS/APC/PM/SOS: skip to ST */
        if (t->st == 6) { t->st = b == '\\' ? 0 : 5; return; }
        if (b == 27) t->st = 6;
        return;
    }
    if (b == 27) { t->st = 1; t->u8n = 0; return; }
    if (t->st == 1) {
        if (b == '[') { t->st = 2; t->npar = 0; t->priv = 0; t->inter = 0; t->par[0] = 0; return; }
        if (b == ']') { t->st = 3; t->nosc = 0; return; }
        if (b == 'P' || b == '_' || b == '^' || b == 'X') { t->st = 5; return; }
        if (b >= 0x20 && b <= 0x2F) { t->st = 7; return; }
        t->st = 0;
        esc(t, b);
        return;
    }
    if (t->st == 7) { if (b >= 0x30) t->st = 0; return; }
    if (t->st == 2) {
        if (b >= '0' && b <= '9') {
            if (t->npar == 0) t->npar = 1;
            t->par[t->npar - 1] = t->par[t->npar - 1] * 10 + (b - '0');
            if (t->par[t->npar - 1] > 65535) t->par[t->npar - 1] = 65535;
        } else if (b == ';' || b == ':') {
            if (t->npar == 0) t->npar = 1;
            if (t->npar < MAXP) t->par[t->npar++] = 0;
        } else if (b >= 0x3C && b <= 0x3F) t->priv = b;
        else if (b >= 0x20 && b <= 0x2F) t->inter = b;
        else if (b >= 0x40 && b <= 0x7E) { t->st = 0; csi(t, b); }
        else if (b < 0x20) control(t, b);
        return;
    }
    /* ground */
    if (t->u8n > 0) {
        if ((b & 0xC0) == 0x80) {
            t->u8 = (t->u8 << 6) | (b & 0x3F);
            if (--t->u8n == 0) put_char(t, t->u8);
            return;
        }
        t->u8n = 0;
        put_char(t, 0xFFFD);
    }
    if (b < 0x20 || b == 0x7F) { control(t, b); return; }
    if (b < 0x80) { put_char(t, b); return; }
    if ((b & 0xE0) == 0xC0) { t->u8 = b & 0x1F; t->u8n = 1; }
    else if ((b & 0xF0) == 0xE0) { t->u8 = b & 0x0F; t->u8n = 2; }
    else if ((b & 0xF8) == 0xF0) { t->u8 = b & 0x07; t->u8n = 3; }
    else put_char(t, 0xFFFD);
}

void nt_feed(nt_term *t, const char *buf, int len)
{
    int i, ox = t->cx, oy = t->cy;
    for (i = 0; i < len; i++) byte(t, (unsigned char)buf[i]);
    if (ox != t->cx || oy != t->cy) { dirty_row(t, oy); dirty_row(t, t->cy); }
}

int nt_reply(nt_term *t, char *buf, int size)
{
    int n = t->nreply < size ? t->nreply : size;
    memcpy(buf, t->reply, n);
    memmove(t->reply, t->reply + n, t->nreply - n);
    t->nreply -= n;
    return n;
}

int nt_reply_pending(nt_term *t) { return t->nreply; }

void nt_focus(nt_term *t, int focused)
{
    if (t->modes[NT_MODE_FOCUS]) put_reply(t, focused ? "\033[I" : "\033[O");
}

const nt_cell *nt_row(nt_term *t, int y) { return &t->scr[t->alt][y * t->cols]; }
int nt_row_wrapped(nt_term *t, int y) { return t->wrapped[t->alt][y]; }

int nt_dirty(nt_term *t, int y)
{
    int vis = t->modes[NT_MODE_CURSOR_VIS];
    if (y == t->dcy && (t->dcx != t->cx || t->dcy != t->cy || t->dvis != vis || t->dshape != t->shape)) return 1;
    if (y == t->cy && (t->dcx != t->cx || t->dcy != t->cy || t->dvis != vis || t->dshape != t->shape)) return 1;
    return t->dirty[y];
}

int nt_take_scroll(nt_term *t, int *top, int *bottom)
{
    int n = t->scroll_bad ? 0 : t->scroll_n;
    *top = t->scroll_top; *bottom = t->scroll_bot;
    t->scroll_n = 0; t->scroll_bad = 0;
    return n;
}

void nt_clear_dirty(nt_term *t)
{
    memset(t->dirty, 0, t->rows);
    t->dcx = t->cx; t->dcy = t->cy; t->dvis = t->modes[NT_MODE_CURSOR_VIS]; t->dshape = t->shape;
    t->scroll_n = 0; t->scroll_bad = 0;
}

int nt_cursor(nt_term *t, int *x, int *y) { *x = t->cx; *y = t->cy; return t->modes[NT_MODE_CURSOR_VIS]; }
int nt_cursor_shape(nt_term *t) { return t->shape; }
int nt_cursor_blink(nt_term *t) { return t->blink; }
int nt_mode(nt_term *t, int mode) { return (mode > 0 && mode < 19) ? t->modes[mode] : 0; }

unsigned int nt_take_events(nt_term *t) { unsigned int e = t->events; t->events = 0; return e; }
const char *nt_title(nt_term *t) { return t->title; }
const char *nt_notify_text(nt_term *t) { return t->notify; }

void nt_set_palette(nt_term *t, int index, unsigned int rgb) { if (index >= 0 && index < 256) t->pal[index] = rgb; }
void nt_set_default_colors(nt_term *t, unsigned int fg, unsigned int bg, unsigned int cur)
{
    t->dfg = fg; t->dbg = bg; t->dcur = cur;
}
unsigned int nt_rgb(nt_term *t, unsigned int color, int is_fg)
{
    if (NT_COLOR_IS_DEFAULT(color)) return is_fg ? t->dfg : t->dbg;
    if (NT_COLOR_IS_RGB(color)) return color & 0xFFFFFF;
    return t->pal[color & 0xFF];
}
unsigned int nt_cursor_rgb(nt_term *t) { return t->dcur; }

int nt_set_history(nt_term *t, int lines) { t->history = lines; return 0; }
int nt_history_count(nt_term *t) { return 0; }
const nt_cell *nt_history_row(nt_term *t, int i, int *ncells) { *ncells = 0; return 0; }

/* ----------------------------------------------------------------- keys */

static int put_s(char *buf, int size, const char *s)
{
    int n = strlen(s);
    if (n > size) return 0;
    memcpy(buf, s, n);
    return n;
}

int nt_key(nt_term *t, int key, unsigned int ch, int mods, char *buf, int size)
{
    static const char *fkeys[] = { "\033OP", "\033OQ", "\033OR", "\033OS", "\033[15~", "\033[17~",
        "\033[18~", "\033[19~", "\033[20~", "\033[21~", "\033[23~", "\033[24~" };
    char tmp[16];
    int n = 0, app = t->modes[NT_MODE_APP_CURSOR];
    switch (key) {
    case NT_KEY_CHAR:
        if (mods & NT_MOD_CTRL) {
            if (ch >= 'a' && ch <= 'z') ch -= 0x60;
            else if (ch >= '@' && ch <= '_') ch -= 0x40;
            else if (ch == ' ' || ch == '2') ch = 0;
            else if (ch == '6') ch = 0x1E;
            else if (ch == '/' || ch == '-') ch = 0x1F;
        }
        if (mods & NT_MOD_META) tmp[n++] = 27;
        n += nt_utf8_encode(ch, tmp + n);
        break;
    case NT_KEY_UP: return put_s(buf, size, app ? "\033OA" : "\033[A");
    case NT_KEY_DOWN: return put_s(buf, size, app ? "\033OB" : "\033[B");
    case NT_KEY_RIGHT:
        if (mods & NT_MOD_META) return put_s(buf, size, "\033f");
        return put_s(buf, size, app ? "\033OC" : "\033[C");
    case NT_KEY_LEFT:
        if (mods & NT_MOD_META) return put_s(buf, size, "\033b");
        return put_s(buf, size, app ? "\033OD" : "\033[D");
    case NT_KEY_HOME: return put_s(buf, size, app ? "\033OH" : "\033[H");
    case NT_KEY_END: return put_s(buf, size, app ? "\033OF" : "\033[F");
    case NT_KEY_PGUP: return put_s(buf, size, "\033[5~");
    case NT_KEY_PGDN: return put_s(buf, size, "\033[6~");
    case NT_KEY_INSERT: return put_s(buf, size, "\033[2~");
    case NT_KEY_DELETE: return put_s(buf, size, "\033[3~");
    case NT_KEY_BACKSPACE: return put_s(buf, size, (mods & NT_MOD_META) ? "\033\177" : "\177");
    case NT_KEY_TAB: return put_s(buf, size, "\t");
    case NT_KEY_BACKTAB: return put_s(buf, size, "\033[Z");
    case NT_KEY_RETURN:
    case NT_KEY_KP_ENTER: return put_s(buf, size, t->modes[NT_MODE_NEWLINE] ? "\r\n" : "\r");
    case NT_KEY_ESCAPE: return put_s(buf, size, "\033");
    default:
        if (key >= NT_KEY_F1 && key < NT_KEY_F1 + 12) return put_s(buf, size, fkeys[key - NT_KEY_F1]);
        return 0;
    }
    if (n > size) return 0;
    memcpy(buf, tmp, n);
    return n;
}

int nt_key_openstep(nt_term *t, const unsigned short *chars, int nchars,
                    const unsigned short *chars_nomod, int nchars_nomod,
                    unsigned int flags, int alt_is_meta, char *buf, int size)
{
    unsigned int c, cn;
    int mods = 0;
    if (nchars < 1) return 0;
    c = chars[0];
    cn = nchars_nomod > 0 ? chars_nomod[0] : c;
    if (flags & NT_NS_SHIFT) mods |= NT_MOD_SHIFT;
    if (flags & NT_NS_CONTROL) mods |= NT_MOD_CTRL;
    if ((flags & NT_NS_ALT) && alt_is_meta) mods |= NT_MOD_META;
    if (c >= 0xF700 && c <= 0xF8FF) {
        switch (c) {
        case 0xF700: return nt_key(t, NT_KEY_UP, 0, mods, buf, size);
        case 0xF701: return nt_key(t, NT_KEY_DOWN, 0, mods, buf, size);
        case 0xF702: return nt_key(t, NT_KEY_LEFT, 0, mods, buf, size);
        case 0xF703: return nt_key(t, NT_KEY_RIGHT, 0, mods, buf, size);
        case 0xF729: return nt_key(t, NT_KEY_HOME, 0, mods, buf, size);
        case 0xF72B: return nt_key(t, NT_KEY_END, 0, mods, buf, size);
        case 0xF72C: return nt_key(t, NT_KEY_PGUP, 0, mods, buf, size);
        case 0xF72D: return nt_key(t, NT_KEY_PGDN, 0, mods, buf, size);
        case 0xF727: return nt_key(t, NT_KEY_INSERT, 0, mods, buf, size);
        case 0xF728: return nt_key(t, NT_KEY_DELETE, 0, mods, buf, size);
        }
        if (c >= 0xF704 && c <= 0xF70F) return nt_key(t, NT_KEY_F1 + (c - 0xF704), 0, mods, buf, size);
        return 0;
    }
    if (c == 0x03 && (flags & NT_NS_NUMPAD)) return nt_key(t, NT_KEY_KP_ENTER, 0, mods, buf, size);
    if (c == 0x19) return nt_key(t, NT_KEY_BACKTAB, 0, mods, buf, size);
    if (c == 0x7F) return nt_key(t, NT_KEY_BACKSPACE, 0, mods, buf, size);
    if (c == 0x0D) return nt_key(t, NT_KEY_RETURN, 0, mods, buf, size);
    if (mods & NT_MOD_META) return nt_key(t, NT_KEY_CHAR, cn, mods & ~NT_MOD_CTRL, buf, size);
    if ((mods & NT_MOD_CTRL) && c >= 0x20 && c < 0x7F) return nt_key(t, NT_KEY_CHAR, cn, NT_MOD_CTRL, buf, size);
    return nt_key(t, NT_KEY_CHAR, c, 0, buf, size);
}

/* ------------------------------------------------------------ encodings */

int nt_wcwidth(unsigned int cp)
{
    if (cp < 0x20 || (cp >= 0x7F && cp < 0xA0)) return -1;
    if ((cp >= 0x300 && cp <= 0x36F) || cp == 0x200B || cp == 0x200D || cp == 0xFE0F) return 0;
    if ((cp >= 0x1100 && cp <= 0x115F) || (cp >= 0x2E80 && cp <= 0xA4CF) ||
        (cp >= 0xAC00 && cp <= 0xD7A3) || (cp >= 0xF900 && cp <= 0xFAFF) ||
        (cp >= 0xFE30 && cp <= 0xFE4F) || (cp >= 0xFF00 && cp <= 0xFF60) ||
        (cp >= 0xFFE0 && cp <= 0xFFE6) || (cp >= 0x1F300 && cp <= 0x1F64F) ||
        (cp >= 0x1F900 && cp <= 0x1F9FF) || (cp >= 0x20000 && cp <= 0x3FFFD))
        return 2;
    return 1;
}

int nt_utf8_encode(unsigned int cp, char *buf)
{
    if (cp < 0x80) { buf[0] = (char)cp; return 1; }
    if (cp < 0x800) { buf[0] = (char)(0xC0 | (cp >> 6)); buf[1] = (char)(0x80 | (cp & 0x3F)); return 2; }
    if (cp < 0x10000) {
        buf[0] = (char)(0xE0 | (cp >> 12)); buf[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
        buf[2] = (char)(0x80 | (cp & 0x3F)); return 3;
    }
    buf[0] = (char)(0xF0 | (cp >> 18)); buf[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
    buf[2] = (char)(0x80 | ((cp >> 6) & 0x3F)); buf[3] = (char)(0x80 | (cp & 0x3F));
    return 4;
}

/* The stub knows only ASCII and a few Latin-1 letters (the real core has NEXTSTEP.TXT). */
int nt_to_nextstep(unsigned int cp)
{
    if (cp < 0x80) return (int)cp;
    switch (cp) {
    case 0x00A9: return 0xA0;
    case 0x00B5: return 0x9D;
    case 0x00DF: return 0xFB;
    }
    return -1;
}

unsigned int nt_from_nextstep(unsigned char b) { return b < 0x80 ? b : 0; }

/* ----------------------------------------------------------------- dump */

struct sbuf { char *buf; int size, len; };

static void sb_put(struct sbuf *s, const char *str, int n)
{
    int i;
    for (i = 0; i < n; i++, s->len++)
        if (s->len < s->size - 1) s->buf[s->len] = str[i];
}

static void sb_str(struct sbuf *s, const char *str) { sb_put(s, str, strlen(str)); }

static void color_str(char *out, unsigned int c)
{
    if (NT_COLOR_IS_RGB(c)) sprintf(out, "#%06X", c & 0xFFFFFF);
    else sprintf(out, "%u", c & 0xFF);
}

static void attr_desc(char *out, const nt_cell *c)
{
    static const struct { int bit; const char *name; } names[] = {
        { NT_ATTR_BOLD, "bold" }, { NT_ATTR_FAINT, "faint" }, { NT_ATTR_ITALIC, "italic" },
        { NT_ATTR_UNDERLINE, "underline" }, { NT_ATTR_BLINK, "blink" }, { NT_ATTR_INVERSE, "inverse" },
        { NT_ATTR_INVISIBLE, "invisible" }, { NT_ATTR_STRIKE, "strike" }, { NT_ATTR_DUNDERLINE, "dunderline" } };
    char col[16];
    int i;
    out[0] = 0;
    if (!NT_COLOR_IS_DEFAULT(c->fg)) { color_str(col, c->fg); strcat(out, " fg="); strcat(out, col); }
    if (!NT_COLOR_IS_DEFAULT(c->bg)) { color_str(col, c->bg); strcat(out, " bg="); strcat(out, col); }
    for (i = 0; i < 9; i++)
        if (c->attr & names[i].bit) { strcat(out, " "); strcat(out, names[i].name); }
    if (!out[0]) strcpy(out, " default");
}

int nt_dump(nt_term *t, char *buf, int size)
{
    static const int dmodes[] = { 1, 5, 6, 7, 9, 25, 66, 1000, 1002, 1003, 1004, 1005, 1006, 2004, 2026, 0 };
    struct sbuf s;
    char line[256], a[128], b[128];
    int x, y, i, first = 1, vis, cx, cy;
    s.buf = buf; s.size = size; s.len = 0;
    vis = nt_cursor(t, &cx, &cy);
    sprintf(line, "size %dx%d cursor %d,%d %s alt=%d modes=", t->cols, t->rows, cy, cx,
            vis ? "visible" : "hidden", t->alt);
    sb_str(&s, line);
    for (i = 0; dmodes[i]; i++)
        if (t->modes[mode_index(1, dmodes[i])]) {
            sprintf(line, "%s?%d", first ? "" : ";", dmodes[i]);
            sb_str(&s, line);
            first = 0;
        }
    sb_str(&s, "\n");
    if (t->title[0]) { sb_str(&s, "title "); sb_str(&s, t->title); sb_str(&s, "\n"); }
    for (y = 0; y < t->rows; y++) {
        const nt_cell *r = nt_row(t, y);
        sprintf(line, "row %d |", y);
        sb_str(&s, line);
        for (x = 0; x < t->cols; x++) {
            char u[4];
            if (r[x].width == 0) continue;
            if (r[x].ch == 0) sb_put(&s, " ", 1);
            else sb_put(&s, u, nt_utf8_encode(r[x].ch, u));
        }
        sb_str(&s, "|\n");
    }
    for (y = 0; y < t->rows; y++) {
        const nt_cell *r = nt_row(t, y);
        int plain = 1, x0;
        for (x = 0; x < t->cols; x++)
            if (r[x].attr || !NT_COLOR_IS_DEFAULT(r[x].fg) || !NT_COLOR_IS_DEFAULT(r[x].bg)) plain = 0;
        if (plain) continue;
        for (x0 = 0; x0 < t->cols; x0 = x) {
            attr_desc(a, &r[x0]);
            for (x = x0 + 1; x < t->cols; x++) { attr_desc(b, &r[x]); if (strcmp(a, b)) break; }
            sprintf(line, "attr %d %d-%d%s\n", y, x0, x - 1, a);
            sb_str(&s, line);
        }
    }
    if (s.size > 0) s.buf[s.len < s.size ? s.len : s.size - 1] = 0;
    return s.len;
}

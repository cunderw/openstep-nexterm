/*
 * ntscreen.c: the screen model. Two buffers (main and alternate), the cursor,
 * the scroll region, printing, erase, insert and delete, resize, and damage.
 */
#include <stdlib.h>
#include <string.h>
#include "ntint.h"
#include "ntcompose_tab.h"

/* DEC special graphics for 0x5F..0x7E (ESC ( 0). */
static const unsigned short dec_graphics[32] = {
    0x00A0, 0x25C6, 0x2592, 0x2409, 0x240C, 0x240D, 0x240A, 0x00B0,
    0x00B1, 0x2424, 0x240B, 0x2518, 0x2510, 0x250C, 0x2514, 0x253C,
    0x23BA, 0x23BB, 0x2500, 0x23BC, 0x23BD, 0x251C, 0x2524, 0x2534,
    0x252C, 0x2502, 0x2264, 0x2265, 0x03C0, 0x2260, 0x00A3, 0x00B7
};

#define ROW(t, y) ((t)->scr[(t)->alt].row[(y)])
#define WRAP(t, y) ((t)->scr[(t)->alt].wrap[(y)])
/* Forget the last printed cell: a combining mark after this is dropped. */
#define FORGET_PRINT(t) ((t)->lp_y = -1)
#define HAS(t, m) (((t)->modes & NT_M(m)) != 0)

void nt__dirty(nt_term *t, int y)
{
    if (y >= 0 && y < t->rows)
        t->dirty[y] = 1;
}

void nt_mark_all_dirty(nt_term *t)
{
    memset(t->dirty, 1, (size_t)t->rows);
    t->sc_state = 2;
    t->sc_n = 0;
}

void nt__blank(nt_term *t, nt_cell *c)
{
    c->ch = 0;
    c->fg = NT_COLOR_DEFAULT;
    c->bg = t->pen.bg;
    c->attr = 0;
    c->width = 1;
    c->spare = 0;
}

static void blank_run(nt_term *t, nt_cell *c, int n)
{
    int i;
    for (i = 0; i < n; i++)
        nt__blank(t, &c[i]);
}

/* Before cells x0..x1 of row r change: break any wide character that crosses the edges. */
static void fix_wide(nt_term *t, nt_cell *r, int x0, int x1)
{
    if (x0 > 0 && x0 < t->cols && r[x0].width == 0)
        nt__blank(t, &r[x0 - 1]);
    if (x1 >= 0 && x1 + 1 < t->cols && r[x1].width == 2)
        nt__blank(t, &r[x1 + 1]);
}

/* ------------------------------------------------------------ damage */

static void account_scroll(nt_term *t, int top, int bot, int n)
{
    int h = bot - top + 1;

    if (t->d_cy >= top && t->d_cy <= bot) {
        t->d_cy -= n;
        if (t->d_cy < top || t->d_cy > bot)
            t->d_cy = -1;
        t->d_moved = 1;
    }
    if (t->sc_state == 2)
        return;
    if (t->sc_state == 0) {
        t->sc_state = 1;
        t->sc_top = top;
        t->sc_bot = bot;
        t->sc_n = n;
    } else if (t->sc_top == top && t->sc_bot == bot) {
        t->sc_n += n;
    } else {
        nt_mark_all_dirty(t);
        return;
    }
    if (t->sc_n >= h || -t->sc_n >= h)
        nt_mark_all_dirty(t);
}

int nt_take_scroll(nt_term *t, int *top, int *bottom)
{
    int n = 0;

    if (t->sc_state == 1 && t->sc_n != 0) {
        n = t->sc_n;
        if (top)
            *top = t->sc_top;
        if (bottom)
            *bottom = t->sc_bot;
    }
    t->sc_state = 0;
    t->sc_n = 0;
    return n;
}

static int cursor_changed(nt_term *t)
{
    int x, y, vis;

    vis = nt_cursor(t, &x, &y);
    return t->d_moved || x != t->d_cx || y != t->d_cy || vis != t->d_vis ||
           nt_cursor_shape(t) != t->d_shape;
}

int nt_dirty(nt_term *t, int y)
{
    if (y < 0 || y >= t->rows)
        return 0;
    if (t->dirty[y])
        return 1;
    if (cursor_changed(t))
        return y == t->d_cy || y == t->cy;
    return 0;
}

void nt_clear_dirty(nt_term *t)
{
    memset(t->dirty, 0, (size_t)t->rows);
    t->sc_state = 0;
    t->sc_n = 0;
    t->d_vis = nt_cursor(t, &t->d_cx, &t->d_cy);
    t->d_shape = nt_cursor_shape(t);
    t->d_moved = 0;
}

/* ------------------------------------------------------------ scrolling */

static void scroll_up_ex(nt_term *t, int top, int bot, int n, int save)
{
    nt_screen *s = &t->scr[t->alt];
    int h = bot - top + 1, i, k;
    nt_cell *p;

    FORGET_PRINT(t);
    if (n <= 0 || h <= 0)
        return;
    if (n > h)
        n = h;
    for (k = 0; k < n; k++) {
        p = s->row[top];
        if (save && !t->alt && top == 0)
            nt__hist_push(t, p, t->cols, s->wrap[top]);
        for (i = top; i < bot; i++) {
            s->row[i] = s->row[i + 1];
            s->wrap[i] = s->wrap[i + 1];
            t->dirty[i] = t->dirty[i + 1];
        }
        s->row[bot] = p;
        s->wrap[bot] = 0;
        t->dirty[bot] = 1;
        blank_run(t, p, t->cols);
    }
    account_scroll(t, top, bot, n);
    nt__sel_scrolled(t, top, bot, n, (save && !t->alt && top == 0) ? n : 0);
}

void nt__scroll_up(nt_term *t, int top, int bot, int n)
{
    scroll_up_ex(t, top, bot, n, 1);
}

void nt__scroll_down(nt_term *t, int top, int bot, int n)
{
    nt_screen *s = &t->scr[t->alt];
    int h = bot - top + 1, i, k;
    nt_cell *p;

    FORGET_PRINT(t);
    if (n <= 0 || h <= 0)
        return;
    if (n > h)
        n = h;
    for (k = 0; k < n; k++) {
        p = s->row[bot];
        for (i = bot; i > top; i--) {
            s->row[i] = s->row[i - 1];
            s->wrap[i] = s->wrap[i - 1];
            t->dirty[i] = t->dirty[i - 1];
        }
        s->row[top] = p;
        s->wrap[top] = 0;
        t->dirty[top] = 1;
        blank_run(t, p, t->cols);
    }
    account_scroll(t, top, bot, -n);
    nt__sel_scrolled(t, top, bot, -n, 0);
}

void nt__index(nt_term *t)
{
    FORGET_PRINT(t);
    t->pending = 0;
    if (t->cy == t->bot)
        nt__scroll_up(t, t->top, t->bot, 1);
    else if (t->cy < t->rows - 1)
        t->cy++;
}

void nt__rindex(nt_term *t)
{
    FORGET_PRINT(t);
    t->pending = 0;
    if (t->cy == t->top)
        nt__scroll_down(t, t->top, t->bot, 1);
    else if (t->cy > 0)
        t->cy--;
}

void nt__newline(nt_term *t)
{
    nt__index(t);
    if (HAS(t, NT_MODE_NEWLINE))
        t->cx = 0;
}

/* ------------------------------------------------------------ printing */

/* The canonical composite of a and b (Unicode NFC), or 0 when there is none. */
static unsigned int compose_pair(unsigned int a, unsigned int b)
{
    int lo = 0, hi = NT_COMPOSE_N - 1, mid;

    /* Hangul (Unicode 3.12): L + V gives LV, and LV + T gives LVT. */
    if (a >= 0x1100 && a <= 0x1112 && b >= 0x1161 && b <= 0x1175)
        return 0xAC00 + ((a - 0x1100) * 21 + (b - 0x1161)) * 28;
    if (a >= 0xAC00 && a <= 0xD7A3 && (a - 0xAC00) % 28 == 0 && b >= 0x11A8 && b <= 0x11C2)
        return a + (b - 0x11A7);
    while (lo <= hi) {
        mid = (lo + hi) / 2;
        if (a < nt_compose_tab[mid][0] || (a == nt_compose_tab[mid][0] && b < nt_compose_tab[mid][1]))
            hi = mid - 1;
        else if (a > nt_compose_tab[mid][0] || b > nt_compose_tab[mid][1])
            lo = mid + 1;
        else
            return nt_compose_tab[mid][2];
    }
    return 0;
}

/*
 * Join cp to the last printed cell (lp_*). The cell gets the precomposed code point.
 * The mark is dropped when nothing was printed since the last cursor move, erase,
 * scroll, resize, screen switch or reset (each clears lp_y), and when the cursor is
 * not where that print left it: BS and CR in ntparse.c move it without a call here.
 * Returns 1 when cp joined; nt_cell holds one code point, so a mark with no
 * precomposed form cannot join.
 */
static int compose(nt_term *t, unsigned int cp)
{
    nt_cell *r;
    unsigned int c;
    int x = t->lp_x;

    if (t->lp_y < 0 || t->lp_y != t->cy || t->lp_alt != t->alt || t->lp_cx != t->cx ||
        t->lp_pending != t->pending)
        return 0;
    r = ROW(t, t->lp_y);
    if (r[x].ch == 0 || r[x].width == 0)
        return 0;
    c = compose_pair(r[x].ch, cp);
    if (c == 0 || nt_wcwidth(c) != r[x].width)
        return 0;
    r[x].ch = c;
    nt__dirty(t, t->cy);
    t->last_ch = c;
    return 1;
}

void nt__print(nt_term *t, unsigned int cp)
{
    int w, cs, i;
    nt_cell *r;

    if (cp >= 0x5F && cp <= 0x7E) {
        cs = t->gl ? t->g1 : t->g0;
        if (cs == 1)
            cp = dec_graphics[cp - 0x5F];
    }
    if (cp < 0x7F)
        w = cp >= 0x20 ? 1 : -1;
    else
        w = nt_wcwidth(cp);
    /*
     * A zero-width mark joins the last printed cell. So do a Hangul vowel jamo
     * after a leading consonant and a trailing consonant after an LV syllable
     * (one wide cell, as tmux shows them). Other zero-width code points are dropped.
     */
    if ((w <= 0 || (cp >= 0x1161 && cp <= 0x11C2)) && compose(t, cp))
        return;
    if (w <= 0)
        return;
    if (w > t->cols)
        return;
    if (t->pending && HAS(t, NT_MODE_AUTOWRAP)) {
        WRAP(t, t->cy) = 1;
        nt__index(t);
        t->cx = 0;
    }
    t->pending = 0;
    if (w == 2 && t->cx == t->cols - 1) {
        /* It does not fit: wrap first, and leave the last cell as it is (tmux, xterm). */
        if (!HAS(t, NT_MODE_AUTOWRAP))
            return;
        WRAP(t, t->cy) = 1;
        nt__index(t);
        t->cx = 0;
    }
    if (HAS(t, NT_MODE_INSERT))
        nt__insert_cells(t, w);
    r = ROW(t, t->cy);
    fix_wide(t, r, t->cx, t->cx + w - 1);
    for (i = 0; i < w; i++) {
        r[t->cx + i].ch = i ? 0 : cp;
        r[t->cx + i].fg = t->pen.fg;
        r[t->cx + i].bg = t->pen.bg;
        r[t->cx + i].attr = t->pen.attr;
        r[t->cx + i].width = (unsigned char)(i ? 0 : w);
        r[t->cx + i].spare = 0;
    }
    nt__dirty(t, t->cy);
    t->last_ch = cp;
    t->last_w = w;
    t->lp_x = t->cx;
    t->lp_y = t->cy;
    t->lp_alt = t->alt;
    if (t->cx + w >= t->cols) {
        t->cx = t->cols - 1;
        t->pending = HAS(t, NT_MODE_AUTOWRAP) ? 1 : 0;
    } else {
        t->cx += w;
    }
    t->lp_cx = t->cx;
    t->lp_pending = t->pending;
}

/* ------------------------------------------------------------ erase */

void nt__erase_cells(nt_term *t, int y, int x0, int x1)
{
    nt_cell *r;

    FORGET_PRINT(t);
    if (y < 0 || y >= t->rows)
        return;
    if (x0 < 0)
        x0 = 0;
    if (x1 >= t->cols)
        x1 = t->cols - 1;
    if (x0 > x1)
        return;
    r = ROW(t, y);
    fix_wide(t, r, x0, x1);
    blank_run(t, r + x0, x1 - x0 + 1);
    nt__dirty(t, y);
}

void nt__erase_display(nt_term *t, int how)
{
    int y;

    /* xterm: ED 0, 1 and 2 clear the pending wrap. ED 3 (scrollback) does not touch the screen. */
    if (how >= 0 && how <= 2)
        t->pending = 0;
    switch (how) {
    case 0:
        nt__erase_cells(t, t->cy, t->cx, t->cols - 1);
        WRAP(t, t->cy) = 0;
        for (y = t->cy + 1; y < t->rows; y++) {
            nt__erase_cells(t, y, 0, t->cols - 1);
            WRAP(t, y) = 0;
        }
        break;
    case 1:
        for (y = 0; y < t->cy; y++) {
            nt__erase_cells(t, y, 0, t->cols - 1);
            WRAP(t, y) = 0;
        }
        nt__erase_cells(t, t->cy, 0, t->cx);
        break;
    case 2:
        for (y = 0; y < t->rows; y++) {
            nt__erase_cells(t, y, 0, t->cols - 1);
            WRAP(t, y) = 0;
        }
        break;
    case 3:
        nt__hist_clear(t);
        nt__sel_reset(t);
        break;
    }
}

void nt__erase_line(nt_term *t, int how)
{
    /* xterm: every EL mode clears the pending wrap. */
    if (how >= 0 && how <= 2)
        t->pending = 0;
    switch (how) {
    case 0:
        nt__erase_cells(t, t->cy, t->cx, t->cols - 1);
        WRAP(t, t->cy) = 0;
        break;
    case 1:
        nt__erase_cells(t, t->cy, 0, t->cx);
        break;
    case 2:
        nt__erase_cells(t, t->cy, 0, t->cols - 1);
        WRAP(t, t->cy) = 0;
        break;
    }
}

/* ------------------------------------------------------------ insert, delete */

void nt__insert_cells(nt_term *t, int n)
{
    nt_cell *r = ROW(t, t->cy);
    int x = t->cx, m;

    FORGET_PRINT(t);
    t->pending = 0;
    if (n <= 0)
        return;
    if (n > t->cols - x)
        n = t->cols - x;
    /* A wide character that starts at x moves whole. One that x cuts in half goes. */
    if (x > 0 && r[x].width == 0) {
        nt__blank(t, &r[x - 1]);
        nt__blank(t, &r[x]);
    }
    m = t->cols - x - n;
    if (m > 0) {
        memmove(r + x + n, r + x, (size_t)m * sizeof(nt_cell));
        /* A wide character pushed half off the edge goes. */
        if (r[t->cols - 1].width == 2)
            nt__blank(t, &r[t->cols - 1]);
    }
    blank_run(t, r + x, n);
    WRAP(t, t->cy) = 0;
    nt__dirty(t, t->cy);
}

void nt__delete_cells(nt_term *t, int n)
{
    nt_cell *r = ROW(t, t->cy);
    int x = t->cx, m;

    FORGET_PRINT(t);
    t->pending = 0;
    if (n <= 0)
        return;
    if (n > t->cols - x)
        n = t->cols - x;
    fix_wide(t, r, x, x + n - 1);
    m = t->cols - x - n;
    if (m > 0)
        memmove(r + x, r + x + n, (size_t)m * sizeof(nt_cell));
    blank_run(t, r + t->cols - n, n);
    WRAP(t, t->cy) = 0;
    nt__dirty(t, t->cy);
}

void nt__insert_lines(nt_term *t, int n)
{
    if (t->cy < t->top || t->cy > t->bot)
        return;
    nt__scroll_down(t, t->cy, t->bot, n);
    t->cx = 0;
    t->pending = 0;
}

void nt__delete_lines(nt_term *t, int n)
{
    if (t->cy < t->top || t->cy > t->bot)
        return;
    scroll_up_ex(t, t->cy, t->bot, n, 0);
    t->cx = 0;
    t->pending = 0;
}

/* ------------------------------------------------------------ cursor */

void nt__goto(nt_term *t, int x, int y)
{
    if (x < 0)
        x = 0;
    if (x >= t->cols)
        x = t->cols - 1;
    if (y < 0)
        y = 0;
    if (y >= t->rows)
        y = t->rows - 1;
    t->cx = x;
    t->cy = y;
    t->pending = 0;
    FORGET_PRINT(t);
}

/* CUP and friends: y is relative to the region in origin mode. */
void nt__goto_origin(nt_term *t, int x, int y)
{
    if (HAS(t, NT_MODE_ORIGIN)) {
        y += t->top;
        if (y > t->bot)
            y = t->bot;
        if (y < t->top)
            y = t->top;
    }
    nt__goto(t, x, y);
}

void nt__tab(nt_term *t, int n)
{
    int x = t->cx;

    FORGET_PRINT(t);
    while (n-- > 0) {
        x++;
        while (x < t->cols - 1 && !t->tabs[x])
            x++;
        if (x >= t->cols - 1) {
            x = t->cols - 1;
            break;
        }
    }
    /* At the last column HT does not move and keeps the pending wrap (xterm, tmux). */
    if (x != t->cx)
        t->pending = 0;
    t->cx = x;
}

void nt__backtab(nt_term *t, int n)
{
    int x = t->cx;

    FORGET_PRINT(t);
    while (n-- > 0 && x > 0) {
        x--;
        while (x > 0 && !t->tabs[x])
            x--;
    }
    t->cx = x;
    t->pending = 0;
}

void nt__save_cursor(nt_term *t)
{
    nt_saved *s = &t->saved[t->alt];

    s->x = t->cx;
    s->y = t->cy;
    s->pending = t->pending;
    s->pen = t->pen;
    s->origin = HAS(t, NT_MODE_ORIGIN);
    s->g0 = t->g0;
    s->g1 = t->g1;
    s->gl = t->gl;
    s->valid = 1;
}

/* DECRC: position, pen, origin mode, charsets and the pending wrap. Not DECAWM. */
void nt__restore_cursor(nt_term *t)
{
    nt_saved *s = &t->saved[t->alt];

    if (!s->valid) {
        /* xterm: DECRC without DECSC goes home and resets the pen. */
        nt__blank(t, &t->pen);
        t->pen.bg = NT_COLOR_DEFAULT;
        t->modes &= ~NT_M(NT_MODE_ORIGIN);
        nt__goto(t, 0, 0);
        return;
    }
    t->pen = s->pen;
    if (s->origin)
        t->modes |= NT_M(NT_MODE_ORIGIN);
    else
        t->modes &= ~NT_M(NT_MODE_ORIGIN);
    t->g0 = s->g0;
    t->g1 = s->g1;
    t->gl = s->gl;
    nt__goto(t, s->x, s->y);
    t->pending = s->pending && t->cx == t->cols - 1;
}

/* ------------------------------------------------------------ modes */

void nt__alt_screen(nt_term *t, int on, int clear, int save_cursor)
{
    FORGET_PRINT(t);
    if (on) {
        /*
         * xterm (charproc.c): ?1049h saves the cursor of the screen in use and clears
         * the alternate screen on every set, also when it is already active.
         * ?47h and ?1047h on the alternate screen do nothing.
         */
        if (save_cursor)
            nt__save_cursor(t);
        if (!t->alt) {
            t->alt = 1;
            t->modes |= NT_M(NT_MODE_ALT_SCREEN);
            nt_mark_all_dirty(t);
            nt__sel_reset(t);
        }
        if (clear)
            nt__erase_display(t, 2);
    } else {
        if (t->alt) {
            if (clear)
                nt__erase_display(t, 2);
            t->alt = 0;
            t->modes &= ~NT_M(NT_MODE_ALT_SCREEN);
            nt_mark_all_dirty(t);
            nt__sel_reset(t);
        }
        if (save_cursor)
            nt__restore_cursor(t);
    }
    t->events |= NT_EV_MODES;
}

void nt__set_mode(nt_term *t, int mode, int on)
{
    unsigned long bit = NT_M(mode);
    unsigned long old = t->modes;

    if (on)
        t->modes |= bit;
    else
        t->modes &= ~bit;
    if (old != t->modes)
        t->events |= NT_EV_MODES;
    if (mode == NT_MODE_REVERSE && old != t->modes)
        nt_mark_all_dirty(t);
}

void nt__soft_reset(nt_term *t)
{
    t->modes &= ~(NT_M(NT_MODE_INSERT) | NT_M(NT_MODE_ORIGIN) | NT_M(NT_MODE_APP_CURSOR) |
                  NT_M(NT_MODE_APP_KEYPAD));
    t->modes |= NT_M(NT_MODE_AUTOWRAP) | NT_M(NT_MODE_CURSOR_VIS);
    t->top = 0;
    t->bot = t->rows - 1;
    t->g0 = t->g1 = t->gl = 0;
    nt__blank(t, &t->pen);
    t->pen.bg = NT_COLOR_DEFAULT;
    t->saved[0].valid = t->saved[1].valid = 0;
    t->pending = 0;
    t->events |= NT_EV_MODES;
}

void nt__decaln(nt_term *t)
{
    int x, y;
    nt_cell *r;

    t->top = 0;
    t->bot = t->rows - 1;
    t->modes &= ~NT_M(NT_MODE_ORIGIN);
    for (y = 0; y < t->rows; y++) {
        r = ROW(t, y);
        for (x = 0; x < t->cols; x++) {
            nt__blank(t, &r[x]);
            r[x].bg = NT_COLOR_DEFAULT;
            r[x].ch = 'E';
        }
        WRAP(t, y) = 0;
        nt__dirty(t, y);
    }
    nt__goto(t, 0, 0);
}

/* ------------------------------------------------------------ allocation */

static void free_screen(nt_screen *s)
{
    free(s->row);
    free(s->block);
    free(s->wrap);
    s->row = 0;
    s->block = 0;
    s->wrap = 0;
}

static int alloc_screen(nt_term *t, nt_screen *s, int cols, int rows)
{
    int y, x;

    s->row = (nt_cell **)malloc((size_t)rows * sizeof(nt_cell *));
    s->block = (nt_cell *)malloc((size_t)rows * (size_t)cols * sizeof(nt_cell));
    s->wrap = (unsigned char *)calloc((size_t)rows, 1);
    if (!s->row || !s->block || !s->wrap) {
        free_screen(s);
        return -1;
    }
    for (y = 0; y < rows; y++) {
        s->row[y] = s->block + (size_t)y * (size_t)cols;
        for (x = 0; x < cols; x++) {
            nt__blank(t, &s->row[y][x]);
            s->row[y][x].bg = NT_COLOR_DEFAULT;
        }
    }
    return 0;
}

static void default_tabs(unsigned char *tabs, int from, int cols)
{
    int x;

    for (x = from; x < cols; x++)
        tabs[x] = (x % 8 == 0 && x > 0) ? 1 : 0;
}

static void hard_reset_state(nt_term *t)
{
    t->modes = NT_M(NT_MODE_AUTOWRAP) | NT_M(NT_MODE_CURSOR_VIS);
    t->alt = 0;
    t->cx = t->cy = t->pending = 0;
    nt__blank(t, &t->pen);
    t->pen.bg = NT_COLOR_DEFAULT;
    t->saved[0].valid = t->saved[1].valid = 0;
    t->top = 0;
    t->bot = t->rows - 1;
    t->cursor_shape = 0;
    t->cursor_blink_style = 1;
    t->blink12 = t->def_cursor_blink;
    /* RIS goes back to the theme colours, as in xterm (OSC 4/10/11/12 changes are lost). */
    if (memcmp(t->palette, t->theme_palette, sizeof(t->palette)) != 0 || t->def_fg != t->theme_fg ||
        t->def_bg != t->theme_bg || t->def_cursor != t->theme_cursor) {
        memcpy(t->palette, t->theme_palette, sizeof(t->palette));
        t->def_fg = t->theme_fg;
        t->def_bg = t->theme_bg;
        t->def_cursor = t->theme_cursor;
        t->events |= NT_EV_COLORS;
    }
    t->g0 = t->g1 = t->gl = 0;
    t->last_ch = 0;
    t->last_w = 0;
    FORGET_PRINT(t);
    t->mouse_x = t->mouse_y = t->mouse_btn = -1;
    t->title[0] = 0;
    t->ntitle_stack = 0;
    t->notify[0] = 0;
    default_tabs(t->tabs, 0, t->cols);
    nt__parser_reset(t);
}

nt_term *nt_new(int cols, int rows)
{
    nt_term *t;

    if (cols < 1 || rows < 1)
        return 0;
    t = (nt_term *)calloc(1, sizeof(nt_term));
    if (!t)
        return 0;
    t->cols = cols;
    t->rows = rows;
    t->pen.bg = NT_COLOR_DEFAULT;
    t->dirty = (unsigned char *)malloc((size_t)rows);
    t->tabs = (unsigned char *)malloc((size_t)cols);
    if (!t->dirty || !t->tabs || alloc_screen(t, &t->scr[0], cols, rows) < 0 ||
        alloc_screen(t, &t->scr[1], cols, rows) < 0) {
        nt_free(t);
        return 0;
    }
    nt__default_palette(t);
    t->hist_want = NT_HIST_DEFAULT;
    if (nt__hist_alloc(t, NT_HIST_STEP < NT_HIST_DEFAULT ? NT_HIST_STEP : NT_HIST_DEFAULT, cols) < 0) {
        nt_free(t);
        return 0;
    }
    t->def_cursor_shape = NT_CURSOR_BLOCK;
    t->def_cursor_blink = 0;
    hard_reset_state(t);
    memset(t->dirty, 1, (size_t)rows);
    t->d_cy = -1;
    t->d_vis = -1;
    return t;
}

void nt_free(nt_term *t)
{
    if (!t)
        return;
    free_screen(&t->scr[0]);
    free_screen(&t->scr[1]);
    free(t->dirty);
    free(t->tabs);
    free(t->hist);
    free(t->hist_len);
    free(t->hist_wrap);
    free(t);
}

void nt_reset(nt_term *t)
{
    int y, s;

    hard_reset_state(t);
    for (s = 0; s < 2; s++)
        for (y = 0; y < t->rows; y++) {
            blank_run(t, t->scr[s].row[y], t->cols);
            t->scr[s].wrap[y] = 0;
        }
    nt_mark_all_dirty(t);
    nt__sel_reset(t);
    t->events |= NT_EV_MODES | NT_EV_TITLE;
}

/* Copy screen src (old size) into dst (new size), with the rows shifted by dy (old row y -> new y + dy). */
static void copy_screen(nt_term *t, nt_screen *dst, nt_screen *src, int ocols, int orows,
                        int ncols, int nrows, int dy)
{
    int y, ny, n;
    nt_cell *r;

    n = ocols < ncols ? ocols : ncols;
    for (y = 0; y < orows; y++) {
        ny = y + dy;
        if (ny < 0 || ny >= nrows)
            continue;
        r = dst->row[ny];
        memcpy(r, src->row[y], (size_t)n * sizeof(nt_cell));
        if (n < ncols && n > 0 && r[n - 1].width == 2)
            nt__blank(t, &r[n - 1]);
        if (n < ocols && n > 0 && src->row[y][n].width == 0 && r[n - 1].width == 2)
            nt__blank(t, &r[n - 1]);
        dst->wrap[ny] = src->wrap[y];
    }
}

int nt_resize(nt_term *t, int cols, int rows)
{
    nt_screen ns[2];
    unsigned char *nd, *ntabs;
    int ocols = t->cols, orows = t->rows, shift = 0, pull = 0, i;

    if (cols < 1 || rows < 1)
        return -1;
    if (cols == ocols && rows == orows)
        return 0;
    memset(ns, 0, sizeof(ns));
    nd = (unsigned char *)malloc((size_t)rows);
    ntabs = (unsigned char *)malloc((size_t)cols);
    if (!nd || !ntabs || alloc_screen(t, &ns[0], cols, rows) < 0 ||
        alloc_screen(t, &ns[1], cols, rows) < 0 ||
        (cols > t->hist_w && t->hist_cap > 0 && nt__hist_alloc(t, t->hist_cap, cols) < 0)) {
        free(nd);
        free(ntabs);
        free_screen(&ns[0]);
        free_screen(&ns[1]);
        return -1;
    }
    /* Main screen: keep the cursor line on the screen; pull lines back when it grows. */
    if (!t->alt) {
        if (t->cy >= rows) {
            shift = t->cy - rows + 1;
            for (i = 0; i < shift; i++)
                nt__hist_push(t, t->scr[0].row[i], ocols, t->scr[0].wrap[i]);
        } else if (rows > orows && t->hist_count > 0) {
            pull = rows - orows;
            if (pull > t->hist_count)
                pull = t->hist_count;
        }
    }
    copy_screen(t, &ns[0], &t->scr[0], ocols, orows, cols, rows, pull - shift);
    copy_screen(t, &ns[1], &t->scr[1], ocols, orows, cols, rows, 0);
    for (i = pull - 1; i >= 0; i--) {
        int w = 0;

        nt__hist_pop(t, ns[0].row[i], cols, &w);
        ns[0].wrap[i] = (unsigned char)w;
    }
    free_screen(&t->scr[0]);
    free_screen(&t->scr[1]);
    t->scr[0] = ns[0];
    t->scr[1] = ns[1];
    memcpy(ntabs, t->tabs, (size_t)(ocols < cols ? ocols : cols));
    if (cols > ocols)
        default_tabs(ntabs, ocols, cols);
    free(t->tabs);
    t->tabs = ntabs;
    free(t->dirty);
    t->dirty = nd;
    t->cols = cols;
    t->rows = rows;
    t->cy += pull - shift;
    nt__goto(t, t->cx, t->cy);
    for (i = 0; i < 2; i++) {
        if (t->saved[i].x >= cols)
            t->saved[i].x = cols - 1;
        if (t->saved[i].y >= rows)
            t->saved[i].y = rows - 1;
    }
    t->top = 0;
    t->bot = rows - 1;
    nt_mark_all_dirty(t);
    t->d_cy = -1;
    nt__sel_reset(t);
    return 0;
}

int nt_cols(nt_term *t) { return t->cols; }
int nt_rows(nt_term *t) { return t->rows; }

const nt_cell *nt_row(nt_term *t, int y)
{
    if (y < 0 || y >= t->rows)
        return 0;
    return ROW(t, y);
}

int nt_row_wrapped(nt_term *t, int y)
{
    if (y < 0 || y >= t->rows)
        return 0;
    return WRAP(t, y);
}

int nt_cursor(nt_term *t, int *x, int *y)
{
    if (x)
        *x = t->cx;
    if (y)
        *y = t->cy;
    return HAS(t, NT_MODE_CURSOR_VIS) ? 1 : 0;
}

int nt_cursor_shape(nt_term *t)
{
    switch (t->cursor_shape) {
    case 0: return t->def_cursor_shape;
    case 3: case 4: return NT_CURSOR_UNDERLINE;
    case 5: case 6: return NT_CURSOR_BAR;
    default: return NT_CURSOR_BLOCK;
    }
}

void nt_set_cursor_default(nt_term *t, int shape, int blink)
{
    t->def_cursor_shape = (shape == NT_CURSOR_UNDERLINE || shape == NT_CURSOR_BAR) ? shape : NT_CURSOR_BLOCK;
    t->def_cursor_blink = blink ? 1 : 0;
    t->blink12 = t->def_cursor_blink;
}

int nt_cursor_blink(nt_term *t)
{
    if (t->cursor_shape == 0)
        return t->blink12 ? 1 : 0;
    return (t->cursor_shape & 1) ? 1 : 0;
}

int nt_mode(nt_term *t, int mode)
{
    if (mode < 0 || mode > 31)
        return 0;
    return HAS(t, mode) ? 1 : 0;
}

unsigned int nt_take_events(nt_term *t)
{
    unsigned int e = t->events;

    t->events = 0;
    return e;
}

const char *nt_title(nt_term *t) { return t->title; }
const char *nt_notify_text(nt_term *t) { return t->notify; }

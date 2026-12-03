/*
 * ntselect.c: the selection, in line space (rules in nt.h).
 *
 * The selection is two inclusive cells in reading order (sel_x0,sel_l0 ..
 * sel_x1,sel_l1). The anchor span is the unit at the start cell (or the whole
 * nt_sel_set range); nt_sel_extend joins it with the unit at the free end.
 * Choices that nt.h leaves open:
 *   - WORD and LINE units follow wrapped lines (nt_line_wrapped), up and down.
 *   - The text gives no "\n" after the last selected line.
 *   - Only the core's own moves and clears (nt__sel_scrolled, nt__sel_reset) set
 *     NT_EV_SELECTION, and only when a selection existed.
 * Lines out of range (nt_set_history can drop lines) read as empty lines.
 */
#include "ntint.h"

/* ntsearch.c uses it too (no prototype in ntint.h: M2.2 does not own that file). */
int nt__sel_edge_cell(nt_term *t, int line, const nt_cell *c, int n, int x);

/* Cells of line L, or 0 with *n = 0. */
static const nt_cell *cells_of(nt_term *t, int line, int *n)
{
    const nt_cell *c = nt_line(t, line, n);

    if (!c)
        *n = 0;
    return c;
}

/* The width of a line of n cells for the selection: at least the screen width. */
static int span_of(nt_term *t, int n)
{
    return n > t->cols ? n : t->cols;
}

/*
 * A wide character that did not fit in the last column wrapped and left that
 * cell as it was. Nonzero when cell x of line L (cells c, n of them) is such a
 * left-over cell: the last cell of a wrapped line, empty, before a wide character.
 */
int nt__sel_edge_cell(nt_term *t, int line, const nt_cell *c, int n, int x)
{
    const nt_cell *d;
    int m;

    if (x != n - 1 || c[x].ch != 0 || c[x].width != 1 || !nt_line_wrapped(t, line))
        return 0;
    d = cells_of(t, line + 1, &m);
    return d && m > 0 && d[0].width == 2;
}

/* Word classes: 0 blank, 1 word, 2 delimiter (each delimiter is a unit of its own). */
static int cell_class(nt_term *t, int x, int line)
{
    const nt_cell *c;
    unsigned int ch;
    int n;

    c = cells_of(t, line, &n);
    if (x < 0 || x >= n)
        return 0;
    if (c[x].width == 0 && x > 0 && c[x - 1].width == 2)
        x--;
    ch = c[x].ch;
    if (ch == 0 || ch == ' ')
        return 0;
    switch (ch) {
    case '"': case '\'': case '(': case ')': case '[': case ']': case '{': case '}':
    case '<': case '>': case '|': case ';': case ',': case '`':
        return 2;
    }
    return 1;
}

/* Step one cell left (dir < 0) or right inside a logical line. 0 at its end. */
static int step1(nt_term *t, int *x, int *line, int dir)
{
    int n;

    if (dir < 0) {
        if (*x > 0) {
            (*x)--;
            return 1;
        }
        if (*line - 1 < -t->hist_count || !nt_line_wrapped(t, *line - 1))
            return 0;
        (*line)--;
        cells_of(t, *line, &n);
        *x = n > 0 ? n - 1 : 0;
        return 1;
    }
    cells_of(t, *line, &n);
    if (*x == n - 1 && *line + 1 < t->rows && nt_line_wrapped(t, *line)) {
        (*line)++;
        *x = 0;
        return 1;
    }
    if (*x + 1 < span_of(t, n)) {
        (*x)++;
        return 1;
    }
    return 0;
}

/* As step1, and pass over the cell that a wrapped wide character left (it is not text). */
static int step(nt_term *t, int *x, int *line, int dir)
{
    const nt_cell *c;
    int n;

    if (!step1(t, x, line, dir))
        return 0;
    c = cells_of(t, *line, &n);
    if (c && *x < n && nt__sel_edge_cell(t, *line, c, n, *x))
        return step1(t, x, line, dir);
    return 1;
}

/* Widen the ends so that both halves of a wide character at either end are inside. */
static void widen(nt_term *t, int *x0, int l0, int *x1, int l1)
{
    const nt_cell *c;
    int n;

    c = cells_of(t, l0, &n);
    if (*x0 > 0 && *x0 < n && c[*x0].width == 0 && c[*x0 - 1].width == 2)
        (*x0)--;
    c = cells_of(t, l1, &n);
    if (*x1 >= 0 && *x1 + 1 < n && c[*x1].width == 2)
        (*x1)++;
}

/* The unit at cell (x, line): its first and last cell. */
static void unit_span(nt_term *t, int x, int line, int unit, int *x0, int *l0, int *x1, int *l1)
{
    int n, k, cx, cl;

    *x0 = *x1 = x;
    *l0 = *l1 = line;
    if (unit == NT_SEL_LINE) {
        while (*l0 - 1 >= -t->hist_count && nt_line_wrapped(t, *l0 - 1))
            (*l0)--;
        while (*l1 + 1 < t->rows && nt_line_wrapped(t, *l1))
            (*l1)++;
        cells_of(t, *l1, &n);
        *x0 = 0;
        *x1 = span_of(t, n) - 1;
        return;
    }
    if (unit == NT_SEL_WORD && (k = cell_class(t, x, line)) != 2) {
        cx = x;
        cl = line;
        while (step(t, &cx, &cl, -1) && cell_class(t, cx, cl) == k) {
            *x0 = cx;
            *l0 = cl;
        }
        cx = x;
        cl = line;
        while (step(t, &cx, &cl, 1) && cell_class(t, cx, cl) == k) {
            *x1 = cx;
            *l1 = cl;
        }
    }
    widen(t, x0, *l0, x1, *l1);
}

/* (x0, l0) comes before (x1, l1) in reading order. */
static int before(int x0, int l0, int x1, int l1)
{
    return l0 < l1 || (l0 == l1 && x0 < x1);
}

/* Into line space; x up to the end of the line (a scrollback line can be wider than nt_cols). */
static void clamp(nt_term *t, int *x, int *line)
{
    int n;

    if (*line < -t->hist_count)
        *line = -t->hist_count;
    if (*line > t->rows - 1)
        *line = t->rows - 1;
    cells_of(t, *line, &n);
    if (*x > span_of(t, n) - 1)
        *x = span_of(t, n) - 1;
    if (*x < 0)
        *x = 0;
}

static void clear_event(nt_term *t)
{
    if (t->sel_on) {
        t->sel_on = 0;
        t->events |= NT_EV_SELECTION;
    }
}

void nt__sel_scrolled(nt_term *t, int top, int bot, int n, int pushed)
{
    if (!t->sel_on || n == 0)
        return;
    if (pushed > 0) {
        /* Lines 0..bot went up by n, and the scrollback with them. */
        if (t->sel_l0 > bot)
            return;
        if (t->sel_l1 > bot) {
            clear_event(t);
            return;
        }
        t->sel_l0 -= n;
        t->sel_l1 -= n;
        t->sel_al0 -= n;
        t->sel_al1 -= n;
        if (t->sel_l0 < -t->hist_count)
            clear_event(t);     /* evicted, or lost with the history off */
        else
            t->events |= NT_EV_SELECTION;
        return;
    }
    /* Rows top..bot moved and nothing went to the scrollback: those rows changed. */
    if (t->sel_l1 >= top && t->sel_l0 <= bot)
        clear_event(t);
}

void nt__sel_reset(nt_term *t)
{
    clear_event(t);
}

void nt_sel_start(nt_term *t, int x, int line, int unit)
{
    if (unit != NT_SEL_WORD && unit != NT_SEL_LINE)
        unit = NT_SEL_CHAR;
    clamp(t, &x, &line);
    t->sel_unit = unit;
    unit_span(t, x, line, unit, &t->sel_ax0, &t->sel_al0, &t->sel_ax1, &t->sel_al1);
    t->sel_x0 = t->sel_ax0;
    t->sel_l0 = t->sel_al0;
    t->sel_x1 = t->sel_ax1;
    t->sel_l1 = t->sel_al1;
    t->sel_on = 1;
}

void nt_sel_extend(nt_term *t, int x, int line)
{
    int fx0, fl0, fx1, fl1;

    if (!t->sel_on) {
        nt_sel_start(t, x, line, NT_SEL_CHAR);
        return;
    }
    clamp(t, &x, &line);
    unit_span(t, x, line, t->sel_unit, &fx0, &fl0, &fx1, &fl1);
    if (before(fx0, fl0, t->sel_ax0, t->sel_al0)) {
        t->sel_x0 = fx0;
        t->sel_l0 = fl0;
        t->sel_x1 = t->sel_ax1;
        t->sel_l1 = t->sel_al1;
    } else {
        t->sel_x0 = t->sel_ax0;
        t->sel_l0 = t->sel_al0;
        if (before(t->sel_ax1, t->sel_al1, fx1, fl1)) {
            t->sel_x1 = fx1;
            t->sel_l1 = fl1;
        } else {
            t->sel_x1 = t->sel_ax1;
            t->sel_l1 = t->sel_al1;
        }
    }
}

void nt_sel_set(nt_term *t, int x0, int line0, int x1, int line1)
{
    int k;

    clamp(t, &x0, &line0);
    clamp(t, &x1, &line1);
    if (before(x1, line1, x0, line0)) {
        k = x0;
        x0 = x1;
        x1 = k;
        k = line0;
        line0 = line1;
        line1 = k;
    }
    widen(t, &x0, line0, &x1, line1);
    t->sel_unit = NT_SEL_CHAR;
    t->sel_x0 = t->sel_ax0 = x0;
    t->sel_l0 = t->sel_al0 = line0;
    t->sel_x1 = t->sel_ax1 = x1;
    t->sel_l1 = t->sel_al1 = line1;
    t->sel_on = 1;
}

void nt_sel_clear(nt_term *t)
{
    t->sel_on = 0;
}

int nt_sel_get(nt_term *t, int *x0, int *line0, int *x1, int *line1)
{
    if (!t->sel_on)
        return 0;
    if (x0)
        *x0 = t->sel_x0;
    if (line0)
        *line0 = t->sel_l0;
    if (x1)
        *x1 = t->sel_x1;
    if (line1)
        *line1 = t->sel_l1;
    return 1;
}

int nt_sel_has(nt_term *t, int x, int line)
{
    return t->sel_on && !before(x, line, t->sel_x0, t->sel_l0) &&
           !before(t->sel_x1, t->sel_l1, x, line);
}

/* Text output with snprintf rules: count every byte, store the ones that fit. */
typedef struct {
    char *buf;
    int size, len;
} sel_out;

static void put(sel_out *o, const char *s, int n)
{
    for (; n > 0; n--, s++) {
        if (o->len < o->size - 1)
            o->buf[o->len] = *s;
        o->len++;
    }
}

int nt_sel_text(nt_term *t, char *buf, int size)
{
    sel_out o;
    const nt_cell *c;
    char u[8];
    int line, n, x, xs, xe, blanks, joins, keep;

    o.buf = buf;
    o.size = size;
    o.len = 0;
    for (line = t->sel_l0; t->sel_on && line <= t->sel_l1; line++) {
        c = cells_of(t, line, &n);
        xs = line == t->sel_l0 ? t->sel_x0 : 0;
        xe = line == t->sel_l1 ? t->sel_x1 : n - 1;
        if (xe > n - 1)
            xe = n - 1;     /* a scrollback line: only its first n cells are valid */
        if (xs > 0 && xs < n && c[xs].width == 0 && c[xs - 1].width == 2)
            xs--;           /* a start on the right half covers the character */
        joins = nt_line_wrapped(t, line);   /* the line goes on in line + 1 */
        /* Blanks at the end of this part are text when the line goes on after them. */
        keep = joins;
        if (line == t->sel_l1)
            for (x = xe + 1; x < n && !keep; x++)
                keep = c[x].width != 0 && c[x].ch != 0 && c[x].ch != ' ';
        blanks = 0;
        for (x = xs; x <= xe; x++) {
            if (c[x].width == 0)
                continue;   /* a right half: the left half gave the character */
            if (c[x].ch == 0 || c[x].ch == ' ') {
                if (!(joins && nt__sel_edge_cell(t, line, c, n, x)))
                    blanks++;
                continue;
            }
            for (; blanks > 0; blanks--)
                put(&o, " ", 1);
            put(&o, u, nt_utf8_encode(c[x].ch, u));
        }
        /* Trailing blanks of a line are cut; inside a line or at a wrap they are text. */
        if (keep) {
            for (; blanks > 0; blanks--)
                put(&o, " ", 1);
        }
        if (line < t->sel_l1 && !joins)
            put(&o, "\n", 1);
    }
    if (size > 0)
        buf[o.len < size ? o.len : size - 1] = 0;
    return o.len;
}

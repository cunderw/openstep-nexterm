/*
 * ntdump.c: the screen dump (the format is in nt.h and the NeXTerm plan).
 * No stdio: the text goes into the caller's buffer with snprintf semantics.
 */
#include <string.h>
#include "ntint.h"

typedef struct dbuf {
    char *p;
    int size, n;
} dbuf;

static void dput(dbuf *d, const char *s, int len)
{
    int i;

    for (i = 0; i < len; i++) {
        if (d->n < d->size - 1)
            d->p[d->n] = s[i];
        d->n++;
    }
}

static void dstr(dbuf *d, const char *s)
{
    dput(d, s, (int)strlen(s));
}

static void dint(dbuf *d, int v)
{
    char tmp[16];

    dput(d, tmp, nt__fmt_int(tmp, v));
}

static void dcolor(dbuf *d, const char *name, unsigned int c)
{
    static const char hx[] = "0123456789ABCDEF";
    char tmp[8];
    int i;

    if (NT_COLOR_IS_DEFAULT(c))
        return;
    dstr(d, " ");
    dstr(d, name);
    if (NT_COLOR_IS_RGB(c)) {
        tmp[0] = '#';
        for (i = 0; i < 6; i++)
            tmp[1 + i] = hx[(c >> (20 - 4 * i)) & 15];
        dput(d, tmp, 7);
    } else {
        dint(d, (int)(c & 0xFF));
    }
}

static int same_style(const nt_cell *a, const nt_cell *b)
{
    return a->fg == b->fg && a->bg == b->bg && a->attr == b->attr;
}

static int plain(const nt_cell *c)
{
    return NT_COLOR_IS_DEFAULT(c->fg) && NT_COLOR_IS_DEFAULT(c->bg) && c->attr == 0;
}

static void dattr(dbuf *d, const nt_cell *c)
{
    static const char *names[9] = { "bold", "faint", "italic", "underline", "blink",
                                    "inverse", "invisible", "strike", "dunderline" };
    int i;

    if (plain(c)) {
        dstr(d, " default");
        return;
    }
    dcolor(d, "fg=", c->fg);
    dcolor(d, "bg=", c->bg);
    for (i = 0; i < 9; i++)
        if (c->attr & (1 << i)) {
            dstr(d, " ");
            dstr(d, names[i]);
        }
}

static const int mode_list[][2] = {
    { 1, NT_MODE_APP_CURSOR }, { 5, NT_MODE_REVERSE }, { 6, NT_MODE_ORIGIN },
    { 7, NT_MODE_AUTOWRAP }, { 9, NT_MODE_MOUSE_X10 }, { 25, NT_MODE_CURSOR_VIS },
    { 66, NT_MODE_APP_KEYPAD }, { 1000, NT_MODE_MOUSE_BUTTON }, { 1002, NT_MODE_MOUSE_DRAG },
    { 1003, NT_MODE_MOUSE_ANY }, { 1004, NT_MODE_FOCUS }, { 1005, NT_MODE_MOUSE_UTF8 },
    { 1006, NT_MODE_MOUSE_SGR }, { 2004, NT_MODE_BRACKET_PASTE }, { 2026, NT_MODE_SYNC }
};

static const nt_cell blank_cell = { 0, NT_COLOR_DEFAULT, NT_COLOR_DEFAULT, 0, 1, 0 };

/*
 * Cell x of a line with n valid cells, as the view shows it. Cells past the end
 * are blank. So is the left half of a wide character in a scrollback line (hist)
 * whose right half is past the end.
 */
static const nt_cell *vcell(const nt_cell *r, int n, int hist, int x)
{
    if (x < n && !(hist && r[x].width == 2 && x + 1 >= n))
        return &r[x];
    return &blank_cell;
}

/* The row and attr lines of view rows 0..rows-1, which show lines top..top+rows-1. */
static void drows(dbuf *d, nt_term *t, int top)
{
    int x, y, x0, n, h, len;
    char u[4];
    const nt_cell *r, *c;

    for (y = 0; y < t->rows; y++) {
        r = nt_line(t, top + y, &n);
        if (!r || n > t->cols)
            n = r ? t->cols : 0;
        h = top + y < 0;
        dstr(d, "row ");
        dint(d, y);
        dstr(d, " |");
        for (x = 0; x < t->cols; x++) {
            c = vcell(r, n, h, x);
            if (c->width == 0)
                continue;
            if (c->ch == 0) {
                dstr(d, " ");
            } else {
                len = nt_utf8_encode(c->ch, u);
                dput(d, u, len);
            }
        }
        dstr(d, "|\n");
    }
    for (y = 0; y < t->rows; y++) {
        r = nt_line(t, top + y, &n);
        if (!r || n > t->cols)
            n = r ? t->cols : 0;
        h = top + y < 0;
        for (x = 0; x < t->cols && plain(vcell(r, n, h, x)); x++)
            ;
        if (x == t->cols)
            continue;
        x0 = 0;
        for (x = 1; x <= t->cols; x++) {
            if (x == t->cols || !same_style(vcell(r, n, h, x), vcell(r, n, h, x0))) {
                dstr(d, "attr ");
                dint(d, y);
                dstr(d, " ");
                dint(d, x0);
                dstr(d, "-");
                dint(d, x - 1);
                dattr(d, vcell(r, n, h, x0));
                dstr(d, "\n");
                x0 = x;
            }
        }
    }
}

static void dend(dbuf *d)
{
    if (d->size > 0)
        d->p[d->n < d->size ? d->n : d->size - 1] = 0;
}

int nt_dump(nt_term *t, char *buf, int size)
{
    dbuf d;
    int i, first = 1;

    d.p = buf;
    d.size = size;
    d.n = 0;
    dstr(&d, "size ");
    dint(&d, t->cols);
    dstr(&d, "x");
    dint(&d, t->rows);
    dstr(&d, " cursor ");
    dint(&d, t->cy);
    dstr(&d, ",");
    dint(&d, t->cx);
    dstr(&d, nt_mode(t, NT_MODE_CURSOR_VIS) ? " visible" : " hidden");
    dstr(&d, t->alt ? " alt=1" : " alt=0");
    dstr(&d, " modes=");
    for (i = 0; i < (int)(sizeof(mode_list) / sizeof(mode_list[0])); i++)
        if (nt_mode(t, mode_list[i][1])) {
            if (!first)
                dstr(&d, ";");
            dstr(&d, "?");
            dint(&d, mode_list[i][0]);
            first = 0;
        }
    if (nt_mode(t, NT_MODE_INSERT)) {
        dstr(&d, first ? "4" : ";4");
        first = 0;
    }
    if (nt_mode(t, NT_MODE_NEWLINE))
        dstr(&d, first ? "20" : ";20");
    dstr(&d, "\n");
    if (t->title[0]) {
        dstr(&d, "title ");
        dstr(&d, t->title);
        dstr(&d, "\n");
    }
    drows(&d, t, 0);
    dend(&d);
    return d.n;
}

int nt_dump_view(nt_term *t, int top, char *buf, int size)
{
    dbuf d;
    int x0, l0, x1, l1;

    d.p = buf;
    d.size = size;
    d.n = 0;
    dstr(&d, "view top=");
    dint(&d, top);
    dstr(&d, " history=");
    dint(&d, t->hist_count);
    dstr(&d, "\n");
    drows(&d, t, top);
    if (nt_sel_get(t, &x0, &l0, &x1, &l1)) {
        dstr(&d, "sel ");
        dint(&d, x0);
        dstr(&d, ",");
        dint(&d, l0);
        dstr(&d, "-");
        dint(&d, x1);
        dstr(&d, ",");
        dint(&d, l1);
        dstr(&d, "\n");
    }
    dend(&d);
    return d.n;
}

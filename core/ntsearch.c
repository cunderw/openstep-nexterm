/*
 * ntsearch.c: search the scrollback and the screen (rules in nt.h).
 *
 * The search walks cells in line space. Each cell that starts a character is a
 * candidate; the match goes on across a wrap (nt_line_wrapped) and stops at
 * any other line end. A right half and the trailing empty cells of a wrapped
 * line (nt__wrap_pad_cell) are not text. Any other empty cell reads as a space.
 * A scrollback line has only its first ncells cells.
 */
#include <stdlib.h>
#include "ntint.h"

#define FAR (1 << 30)   /* a column after the end of every line */

typedef struct {
    nt_term *t;
    const unsigned int *nd;     /* the needle, folded */
    int m;                      /* its code points */
    int exact;                  /* NT_FIND_CASE */
    int x0, l0, x1, l1;         /* the hit */
} find_ctx;

/* ASCII and Latin-1 upper case to lower case (not U+00D7). */
static unsigned int fold(unsigned int cp, int exact)
{
    if (!exact && ((cp >= 'A' && cp <= 'Z') || (cp >= 0xC0 && cp <= 0xDE && cp != 0xD7)))
        return cp + 0x20;
    return cp;
}

static const nt_cell *cells_of(nt_term *t, int line, int *n)
{
    const nt_cell *c = nt_line(t, line, n);

    if (!c)
        *n = 0;
    return c;
}

/* Cell x of line (cells c, n of them) starts a character. */
static int is_text(nt_term *t, int line, const nt_cell *c, int n, int x)
{
    return x < n && c[x].width != 0 && !nt__wrap_pad_cell(t, line, c, n, x);
}

/* Does the needle start at cell x of line? Sets the hit when it does. */
static int match_at(find_ctx *f, int x, int line, const nt_cell *c, int n)
{
    nt_term *t = f->t;
    unsigned int ch;
    int i;

    if (!is_text(t, line, c, n, x))
        return 0;
    f->x0 = x;
    f->l0 = line;
    for (i = 0;; i++) {
        ch = c[x].ch ? c[x].ch : ' ';
        if (fold(ch, f->exact) != f->nd[i])
            return 0;
        if (i == f->m - 1)
            break;
        /* The next character: in this line, or on the next line after a wrap. */
        x += c[x].width == 2 ? 2 : 1;
        while (!is_text(t, line, c, n, x)) {
            if (x < n) {
                x++;
                continue;
            }
            if (line + 1 >= t->rows || !nt_line_wrapped(t, line))
                return 0;
            line++;
            c = cells_of(t, line, &n);
            x = 0;
            if (n == 0)
                return 0;
        }
    }
    f->x1 = c[x].width == 2 ? x + 1 : x;
    f->l1 = line;
    return 1;
}

/* The first line a search covers: the oldest scrollback line, or row 0 on the alternate
   screen (its lines are not in the scrollback, and the view cannot show the main history). */
static int lowest(nt_term *t)
{
    return t->alt ? 0 : -t->hist_count;
}

/* Try every start cell from (ax, al) to (bx, bl), both inclusive, forward or back. */
static int scan(find_ctx *f, int back, int ax, int al, int bx, int bl)
{
    nt_term *t = f->t;
    const nt_cell *c;
    int line, n, x, xs, xe;

    if (al < lowest(t)) {
        al = lowest(t);
        ax = 0;
    }
    if (bl > t->rows - 1) {
        bl = t->rows - 1;
        bx = FAR;
    }
    for (line = back ? bl : al; back ? line >= al : line <= bl; line += back ? -1 : 1) {
        c = cells_of(t, line, &n);
        xs = line == al ? ax : 0;
        xe = line == bl ? bx : n - 1;
        if (xs < 0)
            xs = 0;
        if (xe > n - 1)
            xe = n - 1;
        for (x = back ? xe : xs; back ? x >= xs : x <= xe; x += back ? -1 : 1)
            if (match_at(f, x, line, c, n))
                return 1;
    }
    return 0;
}

int nt_search(nt_term *t, const char *utf8, int len, int flags, int from_x, int from_line,
              int *x0, int *line0, int *x1, int *line1)
{
    find_ctx f;
    unsigned int *nd, cp;
    int i, k, hit, back = (flags & NT_FIND_BACK) != 0, lo = lowest(t);

    if (!utf8 || len <= 0)
        return 0;
    nd = (unsigned int *)malloc((size_t)len * sizeof(unsigned int));
    if (!nd)
        return 0;
    f.t = t;
    f.nd = nd;
    f.m = 0;
    f.exact = (flags & NT_FIND_CASE) != 0;
    for (i = 0; i < len;) {
        cp = (unsigned char)utf8[i++];
        k = 0;
        if (cp >= 0xF0 && cp < 0xF8) {
            cp &= 0x07;
            k = 3;
        } else if (cp >= 0xE0 && cp < 0xF0) {
            cp &= 0x0F;
            k = 2;
        } else if (cp >= 0xC0 && cp < 0xE0) {
            cp &= 0x1F;
            k = 1;
        } else if (cp >= 0x80) {
            cp = 0xFFFD;
        }
        for (; k > 0; k--) {
            if (i >= len || ((unsigned char)utf8[i] & 0xC0) != 0x80) {
                cp = 0xFFFD;
                break;
            }
            cp = (cp << 6) | ((unsigned char)utf8[i++] & 0x3F);
        }
        nd[f.m++] = fold(cp, f.exact);
    }
    /* After (from) to the end, then around once: from the start to (from). Back: mirrored. */
    if (!back)
        hit = scan(&f, 0, from_x + 1, from_line, FAR, t->rows - 1) ||
              scan(&f, 0, 0, lo, from_x, from_line);
    else
        hit = scan(&f, 1, 0, lo, from_x - 1, from_line) ||
              scan(&f, 1, from_x, from_line, FAR, t->rows - 1);
    free(nd);
    if (!hit)
        return 0;
    if (x0)
        *x0 = f.x0;
    if (line0)
        *line0 = f.l0;
    if (x1)
        *x1 = f.x1;
    if (line1)
        *line1 = f.l1;
    return 1;
}

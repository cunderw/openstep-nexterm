/*
 * ntscroll.c: the scrollback ring. Fixed slots of hist_w cells each.
 * It allocates only in nt__hist_alloc (on create, resize or nt_set_history).
 */
#include <stdlib.h>
#include <string.h>
#include "ntint.h"

#define SLOT(t, i) ((t)->hist + (size_t)(i) * (size_t)(t)->hist_w)

int nt__hist_alloc(nt_term *t, int cap, int width)
{
    nt_cell *h = 0;
    int *len = 0;
    int keep, i, from, n;

    if (cap < 0)
        cap = 0;
    if (width < 1)
        width = 1;
    if (cap > 0) {
        h = (nt_cell *)malloc((size_t)cap * (size_t)width * sizeof(nt_cell));
        len = (int *)malloc((size_t)cap * sizeof(int));
        if (!h || !len) {
            free(h);
            free(len);
            return -1;
        }
    }
    keep = t->hist_count < cap ? t->hist_count : cap;
    from = t->hist_count - keep;
    for (i = 0; i < keep; i++) {
        int slot = (t->hist_head + from + i) % t->hist_cap;
        n = t->hist_len[slot];
        if (n > width)
            n = width;
        memcpy(h + (size_t)i * (size_t)width, SLOT(t, slot), (size_t)n * sizeof(nt_cell));
        len[i] = n;
    }
    free(t->hist);
    free(t->hist_len);
    t->hist = h;
    t->hist_len = len;
    t->hist_cap = cap;
    t->hist_w = width;
    t->hist_head = 0;
    t->hist_count = keep;
    return 0;
}

void nt__hist_push(nt_term *t, const nt_cell *cells, int n)
{
    int slot;

    if (t->hist_cap <= 0)
        return;
    if (n > t->hist_w)
        n = t->hist_w;
    if (t->hist_count < t->hist_cap) {
        slot = (t->hist_head + t->hist_count) % t->hist_cap;
        t->hist_count++;
    } else {
        slot = t->hist_head;
        t->hist_head = (t->hist_head + 1) % t->hist_cap;
    }
    memcpy(SLOT(t, slot), cells, (size_t)n * sizeof(nt_cell));
    t->hist_len[slot] = n;
}

/* Take the newest line out of the ring into cells (n cells, blanks after its end). */
int nt__hist_pop(nt_term *t, nt_cell *cells, int n)
{
    int slot, m, i;

    if (t->hist_count <= 0)
        return 0;
    slot = (t->hist_head + t->hist_count - 1) % t->hist_cap;
    m = t->hist_len[slot];
    if (m > n)
        m = n;
    memcpy(cells, SLOT(t, slot), (size_t)m * sizeof(nt_cell));
    if (m > 0 && m < n && cells[m - 1].width == 2)
        nt__blank(t, &cells[m - 1]);
    for (i = m; i < n; i++) {
        nt__blank(t, &cells[i]);
        cells[i].bg = NT_COLOR_DEFAULT;
    }
    t->hist_count--;
    return 1;
}

void nt__hist_clear(nt_term *t)
{
    t->hist_count = 0;
    t->hist_head = 0;
}

int nt_set_history(nt_term *t, int lines)
{
    if (lines < 0)
        lines = 0;
    if (nt__hist_alloc(t, lines, t->cols > t->hist_w ? t->cols : t->hist_w) < 0)
        return -1;
    t->hist_want = lines;
    return 0;
}

int nt_history_count(nt_term *t)
{
    return t->hist_count;
}

const nt_cell *nt_history_row(nt_term *t, int i, int *ncells)
{
    int slot;

    if (i < 0 || i >= t->hist_count) {
        if (ncells)
            *ncells = 0;
        return 0;
    }
    slot = (t->hist_head + i) % t->hist_cap;
    if (ncells)
        *ncells = t->hist_len[slot];
    return SLOT(t, slot);
}

/* ------------------------------------------------------------ line space */

const nt_cell *nt_line(nt_term *t, int line, int *ncells)
{
    if (line >= 0) {
        if (line >= t->rows) {
            if (ncells)
                *ncells = 0;
            return 0;
        }
        if (ncells)
            *ncells = t->cols;
        return nt_row(t, line);
    }
    return nt_history_row(t, t->hist_count + line, ncells);
}

/* The scrollback keeps no wrap flag until M2.1 (pop gives 0 today). */
int nt_line_wrapped(nt_term *t, int line)
{
    if (line >= 0)
        return nt_row_wrapped(t, line);
    return 0;
}

unsigned long nt_history_pushed(nt_term *t)
{
    return t->hist_pushed;
}

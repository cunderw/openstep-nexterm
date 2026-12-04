/*
 * ntscroll.c: the scrollback ring. Fixed slots of hist_w cells each, and one wrap
 * byte for each slot. The ring starts with NT_HIST_STEP slots (or fewer when the
 * set length is less) and grows by NT_HIST_STEP slots each time it is full, until
 * it holds hist_want lines. Then each push takes the slot of the oldest line.
 * It allocates only in nt__hist_alloc and hist_grow.
 *
 * Only the first hist_len[slot] cells of a slot are valid. The rest of the slot is
 * stale (a line pushed at a smaller width into a slot that held a wider line).
 */
#include <stdlib.h>
#include <string.h>
#include "ntint.h"

#define SLOT(t, i) ((t)->hist + (size_t)(i) * (size_t)(t)->hist_w)

int nt__hist_alloc(nt_term *t, int cap, int width)
{
    nt_cell *h = 0;
    int *len = 0;
    unsigned char *wrap = 0;
    int keep, i, from, n;

    if (cap < 0)
        cap = 0;
    if (width < 1)
        width = 1;
    if (cap > 0) {
        h = (nt_cell *)malloc((size_t)cap * (size_t)width * sizeof(nt_cell));
        len = (int *)malloc((size_t)cap * sizeof(int));
        wrap = (unsigned char *)malloc((size_t)cap);
        if (!h || !len || !wrap) {
            free(h);
            free(len);
            free(wrap);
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
        wrap[i] = t->hist_wrap[slot];
    }
    free(t->hist);
    free(t->hist_len);
    free(t->hist_wrap);
    t->hist = h;
    t->hist_len = len;
    t->hist_wrap = wrap;
    t->hist_cap = cap;
    t->hist_w = width;
    t->hist_head = 0;
    t->hist_count = keep;
    return 0;
}

/*
 * The ring is full: add NT_HIST_STEP slots (at most up to hist_want). Returns 1 when
 * it grew. The ring evicts only at its set length, and nt__hist_alloc leaves
 * hist_head at 0, so a full ring that can grow has hist_head 0 and its lines in slot
 * order: realloc keeps them in place. A failed allocation leaves the ring as it was.
 */
static int hist_grow(nt_term *t)
{
    nt_cell *h;
    int *len;
    unsigned char *wrap;
    int cap;

    if (t->hist_cap >= t->hist_want)
        return 0;
    cap = t->hist_want - t->hist_cap > NT_HIST_STEP ? t->hist_cap + NT_HIST_STEP : t->hist_want;
    if (t->hist_head != 0)
        return nt__hist_alloc(t, cap, t->hist_w) == 0;
    h = (nt_cell *)realloc(t->hist, (size_t)cap * (size_t)t->hist_w * sizeof(nt_cell));
    if (!h)
        return 0;
    t->hist = h;
    len = (int *)realloc(t->hist_len, (size_t)cap * sizeof(int));
    if (!len)
        return 0;
    t->hist_len = len;
    wrap = (unsigned char *)realloc(t->hist_wrap, (size_t)cap);
    if (!wrap)
        return 0;
    t->hist_wrap = wrap;
    t->hist_cap = cap;
    return 1;
}

void nt__hist_push(nt_term *t, const nt_cell *cells, int n, int wrap)
{
    int slot;

    if (t->hist_cap <= 0)
        return;
    if (n > t->hist_w)
        n = t->hist_w;
    if (t->hist_count >= t->hist_cap)
        hist_grow(t);
    if (t->hist_count < t->hist_cap) {
        slot = (t->hist_head + t->hist_count) % t->hist_cap;
        t->hist_count++;
    } else {
        slot = t->hist_head;
        t->hist_head = (t->hist_head + 1) % t->hist_cap;
    }
    memcpy(SLOT(t, slot), cells, (size_t)n * sizeof(nt_cell));
    t->hist_len[slot] = n;
    t->hist_wrap[slot] = (unsigned char)(wrap ? 1 : 0);
    t->hist_pushed++;
}

/*
 * Take the newest line out of the ring into cells (n cells, blanks after its end).
 * *wrap (when wrap is not 0) gets its wrap flag.
 */
int nt__hist_pop(nt_term *t, nt_cell *cells, int n, int *wrap)
{
    int slot, m, i;

    if (t->hist_count <= 0)
        return 0;
    slot = (t->hist_head + t->hist_count - 1) % t->hist_cap;
    m = t->hist_len[slot];
    if (m > n)
        m = n;
    memcpy(cells, SLOT(t, slot), (size_t)m * sizeof(nt_cell));
    if (m > 0 && cells[m - 1].width == 2)
        nt__blank(t, &cells[m - 1]);
    for (i = m; i < n; i++) {
        nt__blank(t, &cells[i]);
        cells[i].bg = NT_COLOR_DEFAULT;
    }
    if (wrap)
        *wrap = t->hist_wrap[slot];
    t->hist_count--;
    t->hist_pushed--;
    return 1;
}

void nt__hist_clear(nt_term *t)
{
    t->hist_count = 0;
    t->hist_head = 0;
}

int nt_set_history(nt_term *t, int lines)
{
    int keep, cap;

    if (lines < 0)
        lines = 0;
    /* Slots for the lines kept, in whole steps, but not more than the set length. */
    keep = t->hist_count < lines ? t->hist_count : lines;
    cap = keep > NT_HIST_STEP ? (keep + NT_HIST_STEP - 1) / NT_HIST_STEP * NT_HIST_STEP : NT_HIST_STEP;
    if (cap > lines)
        cap = lines;
    if (nt__hist_alloc(t, cap, t->cols > t->hist_w ? t->cols : t->hist_w) < 0)
        return -1;
    t->hist_want = lines;
    nt__sel_reset(t);
    return 0;
}

int nt_history_limit(nt_term *t)
{
    return t->hist_want;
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

int nt_line_wrapped(nt_term *t, int line)
{
    int i = t->hist_count + line;

    if (line >= 0)
        return nt_row_wrapped(t, line);
    if (i < 0)
        return 0;
    return t->hist_wrap[(t->hist_head + i) % t->hist_cap];
}

unsigned long nt_history_pushed(nt_term *t)
{
    return t->hist_pushed;
}

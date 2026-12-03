/*
 * ntselect.c: the selection, in line space (rules in nt.h).
 * M2.0 stub: no selection exists yet. M2.2 writes the bodies.
 */
#include "ntint.h"

void nt__sel_scrolled(nt_term *t, int top, int bot, int n, int pushed)
{
    (void)t;
    (void)top;
    (void)bot;
    (void)n;
    (void)pushed;
}

void nt__sel_reset(nt_term *t)
{
    (void)t;
}

void nt_sel_start(nt_term *t, int x, int line, int unit)
{
    (void)t;
    (void)x;
    (void)line;
    (void)unit;
}

void nt_sel_extend(nt_term *t, int x, int line)
{
    (void)t;
    (void)x;
    (void)line;
}

void nt_sel_set(nt_term *t, int x0, int line0, int x1, int line1)
{
    (void)t;
    (void)x0;
    (void)line0;
    (void)x1;
    (void)line1;
}

void nt_sel_clear(nt_term *t)
{
    (void)t;
}

int nt_sel_get(nt_term *t, int *x0, int *line0, int *x1, int *line1)
{
    (void)t;
    (void)x0;
    (void)line0;
    (void)x1;
    (void)line1;
    return 0;
}

int nt_sel_has(nt_term *t, int x, int line)
{
    (void)t;
    (void)x;
    (void)line;
    return 0;
}

int nt_sel_text(nt_term *t, char *buf, int size)
{
    (void)t;
    if (size > 0)
        buf[0] = 0;
    return 0;
}

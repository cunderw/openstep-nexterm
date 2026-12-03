/*
 * ntsearch.c: search the scrollback and the screen (rules in nt.h).
 * M2.0 stub: never a hit. M2.2 writes the body.
 */
#include "ntint.h"

int nt_search(nt_term *t, const char *utf8, int len, int flags, int from_x, int from_line,
              int *x0, int *line0, int *x1, int *line1)
{
    (void)t;
    (void)utf8;
    (void)len;
    (void)flags;
    (void)from_x;
    (void)from_line;
    (void)x0;
    (void)line0;
    (void)x1;
    (void)line1;
    return 0;
}

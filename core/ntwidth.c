/*
 * ntwidth.c: character width (Unicode 15.1, see tools/gen-width.py).
 */
#include "ntint.h"
#include "ntwidth_tab.h"

static int in_table(const unsigned int (*tab)[2], int n, unsigned int cp)
{
    int lo = 0, hi = n - 1, mid;

    if (n <= 0 || cp < tab[0][0] || cp > tab[n - 1][1])
        return 0;
    while (lo <= hi) {
        mid = (lo + hi) / 2;
        if (cp < tab[mid][0])
            hi = mid - 1;
        else if (cp > tab[mid][1])
            lo = mid + 1;
        else
            return 1;
    }
    return 0;
}

int nt_wcwidth(unsigned int cp)
{
    if (cp < 0x20 || (cp >= 0x7F && cp < 0xA0))
        return -1;
    if (cp < 0x300 && cp != 0xAD)
        return 1;
    if (cp > 0x10FFFF)
        return 1;
    if (in_table(nt_zero_tab, NT_ZERO_N, cp))
        return 0;
    if (in_table(nt_wide_tab, NT_WIDE_N, cp))
        return 2;
    /* Unassigned code points in the CJK planes are wide (EastAsianWidth.txt header). */
    if ((cp >= 0x20000 && cp <= 0x2FFFD) || (cp >= 0x30000 && cp <= 0x3FFFD))
        return 2;
    return 1;
}

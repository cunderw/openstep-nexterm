/*
 * ntenc.c: the NeXTSTEP font encoding (NEXTSTEP.TXT from unicode.org).
 * Courier and Ohlfs in the guest draw bytes 0x80..0xFF in this encoding
 * (M1.0 font probe, test/probes/fontenc.m).
 */
#include "ntint.h"
#include "ntenc_tab.h"

unsigned int nt_from_nextstep(unsigned char b)
{
    unsigned int u;

    if (b < 0x80)
        return b;
    u = nt_nextstep_tab[b - 0x80];
    return u == 0xFFFD ? 0 : u;
}

int nt_to_nextstep(unsigned int cp)
{
    int lo = 0, hi = NT_NEXTSTEP_REV_N - 1, mid;

    if (cp < 0x80)
        return (int)cp;
    while (lo <= hi) {
        mid = (lo + hi) / 2;
        if (cp < nt_nextstep_rev[mid][0])
            hi = mid - 1;
        else if (cp > nt_nextstep_rev[mid][0])
            lo = mid + 1;
        else
            return nt_nextstep_rev[mid][1];
    }
    return -1;
}

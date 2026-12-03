/*
 * ntutf8.c: UTF-8 encoding and small text helpers.
 * The decoder lives in ntparse.c, because it runs inside the parser's ground state.
 */
#include "ntint.h"

int nt_utf8_encode(unsigned int cp, char *buf)
{
    if (cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF))
        cp = 0xFFFD;
    if (cp < 0x80) {
        buf[0] = (char)cp;
        return 1;
    }
    if (cp < 0x800) {
        buf[0] = (char)(0xC0 | (cp >> 6));
        buf[1] = (char)(0x80 | (cp & 0x3F));
        return 2;
    }
    if (cp < 0x10000) {
        buf[0] = (char)(0xE0 | (cp >> 12));
        buf[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
        buf[2] = (char)(0x80 | (cp & 0x3F));
        return 3;
    }
    buf[0] = (char)(0xF0 | (cp >> 18));
    buf[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
    buf[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
    buf[3] = (char)(0x80 | (cp & 0x3F));
    return 4;
}

/* Decimal digits of v (v >= 0 or negative) into buf. Returns the length. No NUL. */
int nt__fmt_int(char *buf, int v)
{
    char tmp[16];
    int n = 0, i = 0;
    unsigned int u;

    if (v < 0) {
        buf[i++] = '-';
        u = (unsigned int)(-(v + 1)) + 1U;
    } else {
        u = (unsigned int)v;
    }
    do {
        tmp[n++] = (char)('0' + u % 10U);
        u /= 10U;
    } while (u && n < 15);
    while (n > 0)
        buf[i++] = tmp[--n];
    return i;
}

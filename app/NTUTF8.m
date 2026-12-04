/*
 * NTUTF8.m: UTF-8 and NSString by hand (rules in NTUTF8.h).
 */
#import "NTUTF8.h"
#include <stdlib.h>

NSString *NTUTF8String(const char *s, int n)
{
    const unsigned char *p = (const unsigned char *)s, *e = p + n;
    unichar *u = (unichar *)malloc(sizeof(unichar) * (n + 1)), *o = u;
    unsigned int c, k, i, min;
    NSString *str;

    while (p < e) {
        c = *p++;
        if (c < 0x80) { *o++ = c; continue; }
        if (c >= 0xC2 && c <= 0xDF) { k = 1; c &= 0x1F; min = 0x80; }
        else if (c >= 0xE0 && c <= 0xEF) { k = 2; c &= 0x0F; min = 0x800; }
        else if (c >= 0xF0 && c <= 0xF4) { k = 3; c &= 0x07; min = 0x10000; }
        else { *o++ = 0xFFFD; continue; }
        for (i = 0; i < k && p < e && (*p & 0xC0) == 0x80; i++) c = (c << 6) | (*p++ & 0x3F);
        if (i < k || c < min || c > 0x10FFFF || (c >= 0xD800 && c <= 0xDFFF)) *o++ = 0xFFFD;
        else if (c >= 0x10000) { c -= 0x10000; *o++ = 0xD800 | (c >> 10); *o++ = 0xDC00 | (c & 0x3FF); }
        else *o++ = c;
    }
    str = [NSString stringWithCharacters:u length:o - u];
    free(u);
    return str;
}

char *NTUTF8Bytes(NSString *str, int *len)
{
    int n = [str length], i;
    unichar *u = (unichar *)malloc(sizeof(unichar) * (n + 1));
    unsigned char *b = (unsigned char *)malloc(n * 3 + 1), *o = b;
    unsigned int c;

    [str getCharacters:u];
    for (i = 0; i < n; i++) {
        c = u[i];
        if (c >= 0xD800 && c <= 0xDBFF && i + 1 < n && u[i + 1] >= 0xDC00 && u[i + 1] <= 0xDFFF) {
            c = 0x10000 + ((c - 0xD800) << 10) + (u[++i] - 0xDC00);
            *o++ = 0xF0 | (c >> 18);
            *o++ = 0x80 | ((c >> 12) & 0x3F);
            *o++ = 0x80 | ((c >> 6) & 0x3F);
            *o++ = 0x80 | (c & 0x3F);
            continue;
        }
        if (c >= 0xD800 && c <= 0xDFFF) c = 0xFFFD;
        if (c < 0x80) *o++ = c;
        else if (c < 0x800) { *o++ = 0xC0 | (c >> 6); *o++ = 0x80 | (c & 0x3F); }
        else { *o++ = 0xE0 | (c >> 12); *o++ = 0x80 | ((c >> 6) & 0x3F); *o++ = 0x80 | (c & 0x3F); }
    }
    *o = 0;
    free(u);
    *len = o - b;
    return (char *)b;
}

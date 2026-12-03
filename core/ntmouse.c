/*
 * ntmouse.c: mouse reports, paste and shell quote encoders (rules in nt.h).
 * M2.0 stub: every encoder gives nothing. M2.3 writes the bodies.
 */
#include "ntint.h"

int nt_mouse_mode(nt_term *t)
{
    (void)t;
    return 0;
}

int nt_mouse(nt_term *t, int event, int button, int x, int y, int mods, char *buf, int size)
{
    (void)t;
    (void)event;
    (void)button;
    (void)x;
    (void)y;
    (void)mods;
    (void)buf;
    (void)size;
    return 0;
}

int nt_paste(nt_term *t, const char *utf8, int len, char *buf, int size)
{
    (void)t;
    (void)utf8;
    (void)len;
    (void)buf;
    (void)size;
    return 0;
}

int nt_shell_quote(const char *path, char *buf, int size)
{
    (void)path;
    if (size > 0)
        buf[0] = 0;
    return 0;
}

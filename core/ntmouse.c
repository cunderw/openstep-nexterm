/*
 * ntmouse.c: mouse reports, paste and shell quote encoders (rules in nt.h).
 *
 * Mouse modes: ?1002 and ?1003 report press, drag and release; ?1000 press and
 * release; ?9 presses only. When several are set, the one that reports the most
 * wins. ?9 sends no modifiers (as xterm's X10 mode). A drag needs a button down
 * (t->mouse_btn, set by a press, cleared by a release), as in xterm.
 */
#include "ntint.h"

#define HAS(t, m) (((t)->modes & NT_M(m)) != 0)

typedef struct mbuf {
    char *p;
    int size, n;
} mbuf;

static void put(mbuf *k, int c)
{
    if (k->n < k->size)
        k->p[k->n] = (char)c;
    k->n++;
}

static void put_int(mbuf *k, int v)
{
    char tmp[16];
    int n = nt__fmt_int(tmp, v), i;

    for (i = 0; i < n; i++)
        put(k, tmp[i]);
}

/* One X10 or ?1005 value (32 + v). 0: the value does not fit the encoding. */
static int put_val(mbuf *k, int v, int utf8)
{
    v += 32;
    if (v < 128 || (!utf8 && v <= 255)) {
        put(k, v);
        return 1;
    }
    if (!utf8 || v > 0x7FF)
        return 0;
    put(k, 0xC0 | (v >> 6));
    put(k, 0x80 | (v & 0x3F));
    return 1;
}

int nt_mouse_mode(nt_term *t)
{
    return HAS(t, NT_MODE_MOUSE_X10) || HAS(t, NT_MODE_MOUSE_BUTTON) ||
           HAS(t, NT_MODE_MOUSE_DRAG) || HAS(t, NT_MODE_MOUSE_ANY);
}

int nt_mouse(nt_term *t, int event, int button, int x, int y, int mods, char *buf, int size)
{
    mbuf k;
    int drag = HAS(t, NT_MODE_MOUSE_DRAG) || HAS(t, NT_MODE_MOUSE_ANY);
    int release = drag || HAS(t, NT_MODE_MOUSE_BUTTON);
    int b;

    if (!nt_mouse_mode(t) || button < 0 || button > 2)
        return 0;
    if (x < 0)
        x = 0;
    if (x >= t->cols)
        x = t->cols - 1;
    if (y < 0)
        y = 0;
    if (y >= t->rows)
        y = t->rows - 1;

    switch (event) {
    case NT_MOUSE_PRESS:
        break;
    case NT_MOUSE_RELEASE:
        if (!release)
            return 0;
        break;
    case NT_MOUSE_DRAG:
        if (!drag || t->mouse_btn < 0 || (x == t->mouse_x && y == t->mouse_y))
            return 0;
        break;
    default:
        return 0;
    }

    b = button;
    if (release) {
        if (mods & NT_MOD_SHIFT)
            b += 4;
        if (mods & NT_MOD_META)
            b += 8;
        if (mods & NT_MOD_CTRL)
            b += 16;
    }
    if (event == NT_MOUSE_DRAG)
        b += 32;

    k.p = buf;
    k.size = size;
    k.n = 0;
    put(&k, 0x1B);
    put(&k, '[');
    if (HAS(t, NT_MODE_MOUSE_SGR)) {
        put(&k, '<');
        put_int(&k, b);
        put(&k, ';');
        put_int(&k, x + 1);
        put(&k, ';');
        put_int(&k, y + 1);
        put(&k, event == NT_MOUSE_RELEASE ? 'm' : 'M');
    } else {
        int utf8 = HAS(t, NT_MODE_MOUSE_UTF8);

        if (event == NT_MOUSE_RELEASE)
            b = (b & ~3) | 3;   /* X10 release: button 3, the modifiers stay */
        put(&k, 'M');
        put(&k, 32 + b);
        if (!put_val(&k, x + 1, utf8) || !put_val(&k, y + 1, utf8))
            return 0;
    }
    /* A cut report is a broken sequence on the pty: send nothing when it does not fit. */
    if (k.n > size)
        return 0;

    t->mouse_x = x;
    t->mouse_y = y;
    if (event == NT_MOUSE_PRESS)
        t->mouse_btn = button;
    else if (event == NT_MOUSE_RELEASE)
        t->mouse_btn = -1;
    return k.n;
}

int nt_paste(nt_term *t, const char *utf8, int len, char *buf, int size)
{
    mbuf k;
    int i, br = HAS(t, NT_MODE_BRACKET_PASTE), prev = 0;
    static const char open[] = "\033[200~", close[] = "\033[201~";

    k.p = buf;
    k.size = size;
    k.n = 0;
    if (br)
        for (i = 0; open[i]; i++)
            put(&k, open[i]);
    for (i = 0; i < len; i++) {
        int c = (unsigned char)utf8[i];

        if (c == 0x1B)
            continue;
        if (c == '\n') {
            if (prev != '\r')
                put(&k, '\r');
        } else {
            put(&k, c);
        }
        prev = c;
    }
    if (br)
        for (i = 0; close[i]; i++)
            put(&k, close[i]);
    /* A cut paste could lose the closing bracket: send nothing when it does not fit. */
    return k.n <= size ? k.n : 0;
}

int nt_shell_quote(const char *path, char *buf, int size)
{
    mbuf k;

    k.p = buf;
    k.size = size;
    k.n = 0;
    put(&k, '\'');
    for (; *path; path++) {
        if (*path == '\'') {
            put(&k, '\'');
            put(&k, '\\');
            put(&k, '\'');
        }
        put(&k, *path);
    }
    put(&k, '\'');
    if (size > 0)
        buf[k.n < size ? k.n : size - 1] = 0;
    return k.n;
}

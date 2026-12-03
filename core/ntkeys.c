/*
 * ntkeys.c: the key encoder (xterm sequences). See test/KEYS.txt for the
 * OPENSTEP key facts that nt_key_openstep handles.
 */
#include "ntint.h"

#define HAS(t, m) (((t)->modes & NT_M(m)) != 0)

typedef struct kbuf {
    char *p;
    int size, n;
} kbuf;

static void put(kbuf *k, int c)
{
    if (k->n < k->size)
        k->p[k->n] = (char)c;
    k->n++;
}

static void puts_(kbuf *k, const char *s)
{
    while (*s)
        put(k, (unsigned char)*s++);
}

static void put_int(kbuf *k, int v)
{
    char tmp[16];
    int n = nt__fmt_int(tmp, v), i;

    for (i = 0; i < n; i++)
        put(k, tmp[i]);
}

/* xterm modifier parameter: 1 + shift(1) + alt(2) + ctrl(4). */
static int modparam(int mods)
{
    return 1 + ((mods & NT_MOD_SHIFT) ? 1 : 0) + ((mods & NT_MOD_META) ? 2 : 0) +
           ((mods & NT_MOD_CTRL) ? 4 : 0);
}

/* CSI 1;m X, or SS3 X / CSI X without modifiers. */
static void cursor_key(nt_term *t, kbuf *k, int mods, int final)
{
    int m = modparam(mods);

    if (m > 1) {
        puts_(k, "\033[1;");
        put_int(k, m);
        put(k, final);
    } else if (HAS(t, NT_MODE_APP_CURSOR)) {
        puts_(k, "\033O");
        put(k, final);
    } else {
        puts_(k, "\033[");
        put(k, final);
    }
}

/* CSI n ~ or CSI n;m ~ */
static void tilde_key(kbuf *k, int mods, int num)
{
    int m = modparam(mods);

    puts_(k, "\033[");
    put_int(k, num);
    if (m > 1) {
        put(k, ';');
        put_int(k, m);
    }
    put(k, '~');
}

/* Control plus a character, as xterm: returns the control byte or -1. */
static int ctrl_char(unsigned int ch)
{
    if (ch >= 'a' && ch <= 'z')
        return (int)(ch - 'a' + 1);
    if (ch >= '@' && ch <= '_')
        return (int)(ch - '@');
    switch (ch) {
    case ' ': case '2': return 0;
    case '3': return 0x1B;
    case '4': return 0x1C;
    case '5': return 0x1D;
    case '6': case '~': return 0x1E;
    case '7': case '/': case '-': return 0x1F;
    case '8': case '?': return 0x7F;
    default: return -1;
    }
}

int nt_key(nt_term *t, int key, unsigned int ch, int mods, char *buf, int size)
{
    kbuf k;
    char u[4];
    int i, n, c;
    static const int fnum[20] = { 0, 0, 0, 0, 15, 17, 18, 19, 20, 21, 23, 24,
                                  25, 26, 28, 29, 31, 32, 33, 34 };

    k.p = buf;
    k.size = size;
    k.n = 0;
    switch (key) {
    case NT_KEY_UP: cursor_key(t, &k, mods, 'A'); break;
    case NT_KEY_DOWN: cursor_key(t, &k, mods, 'B'); break;
    case NT_KEY_RIGHT: cursor_key(t, &k, mods, 'C'); break;
    case NT_KEY_LEFT: cursor_key(t, &k, mods, 'D'); break;
    case NT_KEY_HOME: cursor_key(t, &k, mods, 'H'); break;
    case NT_KEY_END: cursor_key(t, &k, mods, 'F'); break;
    case NT_KEY_INSERT: tilde_key(&k, mods, 2); break;
    case NT_KEY_DELETE: tilde_key(&k, mods, 3); break;
    case NT_KEY_PGUP: tilde_key(&k, mods, 5); break;
    case NT_KEY_PGDN: tilde_key(&k, mods, 6); break;
    case NT_KEY_BACKSPACE:
        if (mods & NT_MOD_META)
            put(&k, 0x1B);
        put(&k, (mods & NT_MOD_CTRL) ? 0x08 : 0x7F);
        break;
    case NT_KEY_TAB:
        if (mods & NT_MOD_SHIFT) {
            puts_(&k, "\033[Z");
        } else {
            if (mods & NT_MOD_META)
                put(&k, 0x1B);
            put(&k, 0x09);
        }
        break;
    case NT_KEY_BACKTAB: puts_(&k, "\033[Z"); break;
    case NT_KEY_RETURN:
        if (mods & NT_MOD_META)
            put(&k, 0x1B);
        put(&k, 0x0D);
        if (HAS(t, NT_MODE_NEWLINE))
            put(&k, 0x0A);
        break;
    case NT_KEY_KP_ENTER:
        if (HAS(t, NT_MODE_APP_KEYPAD)) {
            puts_(&k, "\033OM");
        } else {
            put(&k, 0x0D);
            if (HAS(t, NT_MODE_NEWLINE))
                put(&k, 0x0A);
        }
        break;
    case NT_KEY_ESCAPE:
        if (mods & NT_MOD_META)
            put(&k, 0x1B);
        put(&k, 0x1B);
        break;
    case NT_KEY_CHAR:
        if (mods & NT_MOD_CTRL) {
            c = ctrl_char(ch);
            if (c >= 0) {
                if (mods & NT_MOD_META)
                    put(&k, 0x1B);
                put(&k, c);
                break;
            }
        }
        if (mods & NT_MOD_META)
            put(&k, 0x1B);
        n = nt_utf8_encode(ch, u);
        for (i = 0; i < n; i++)
            put(&k, (unsigned char)u[i]);
        break;
    default:
        if (key >= NT_KEY_F1 && key < NT_KEY_F1 + 20) {
            n = key - NT_KEY_F1;
            if (n < 4) {
                int m = modparam(mods);
                if (m > 1) {
                    puts_(&k, "\033[1;");
                    put_int(&k, m);
                } else {
                    puts_(&k, "\033O");
                }
                put(&k, 'P' + n);
            } else {
                tilde_key(&k, mods, fnum[n]);
            }
        }
        break;
    }
    /* A cut sequence is a broken key on the pty: send nothing when it does not fit. */
    return k.n <= size ? k.n : 0;
}

/* OpenStep function-key characters (NSUpArrowFunctionKey = 0xF700 ...). */
static int ns_function_key(unsigned int c)
{
    if (c >= 0xF704 && c <= 0xF717)
        return NT_KEY_F1 + (int)(c - 0xF704);
    switch (c) {
    case 0xF700: return NT_KEY_UP;
    case 0xF701: return NT_KEY_DOWN;
    case 0xF702: return NT_KEY_LEFT;
    case 0xF703: return NT_KEY_RIGHT;
    case 0xF727: return NT_KEY_INSERT;
    case 0xF728: return NT_KEY_DELETE;
    case 0xF729: return NT_KEY_HOME;
    case 0xF72B: return NT_KEY_END;
    case 0xF72C: return NT_KEY_PGUP;
    case 0xF72D: return NT_KEY_PGDN;
    default: return -1;
    }
}

int nt_key_openstep(nt_term *t, const unsigned short *chars, int nchars,
                    const unsigned short *chars_nomod, int nchars_nomod,
                    unsigned int flags, int alt_is_meta, char *buf, int size)
{
    unsigned int c, c0;
    int mods = 0, key;

    if (nchars <= 0 && nchars_nomod <= 0)
        return 0;
    if (flags & NT_NS_COMMAND)
        return 0;   /* Command is for menu key equivalents */
    c = nchars > 0 ? chars[0] : chars_nomod[0];
    c0 = nchars_nomod > 0 ? chars_nomod[0] : c;
    if (nchars > 1 && c >= 0xD800 && c <= 0xDBFF && chars[1] >= 0xDC00 && chars[1] <= 0xDFFF)
        c = 0x10000 + ((c - 0xD800) << 10) + (chars[1] - 0xDC00U);
    if (flags & NT_NS_SHIFT)
        mods |= NT_MOD_SHIFT;
    if (flags & NT_NS_CONTROL)
        mods |= NT_MOD_CTRL;
    if (alt_is_meta && (flags & NT_NS_ALT))
        mods |= NT_MOD_META;

    key = ns_function_key(c);
    if (key >= 0)
        return nt_key(t, key, 0, mods, buf, size);
    if (c == 0x03 && c0 == 0x03 && (flags & NT_NS_NUMPAD))
        return nt_key(t, NT_KEY_KP_ENTER, 0, mods, buf, size);
    /* Shift-Tab arrives as 0x19 in both strings; Ctrl-Y is 0x19 with 'y' (test/KEYS.txt). */
    if ((c == 0x19 && c0 == 0x19) || (c == 0x09 && (mods & NT_MOD_SHIFT)))
        return nt_key(t, NT_KEY_BACKTAB, 0, mods, buf, size);
    if (c == 0x7F)
        return nt_key(t, NT_KEY_BACKSPACE, 0, mods, buf, size);
    if (c == 0x0D)
        return nt_key(t, NT_KEY_RETURN, 0, mods & ~NT_MOD_SHIFT, buf, size);
    if (c == 0x09)
        return nt_key(t, NT_KEY_TAB, 0, mods, buf, size);
    if (c == 0x1B && !(mods & NT_MOD_CTRL))
        return nt_key(t, NT_KEY_ESCAPE, 0, mods, buf, size);
    if ((flags & NT_NS_NUMPAD) && HAS(t, NT_MODE_APP_KEYPAD) && !(mods & NT_MOD_CTRL)) {
        static const char kp_from[] = "0123456789.+-*/=";
        static const char kp_to[] = "pqrstuvwxynkmjoX";
        int i;
        for (i = 0; kp_from[i]; i++)
            if (c == (unsigned char)kp_from[i]) {
                if (size >= 3) {
                    buf[0] = 0x1B;
                    buf[1] = 'O';
                    buf[2] = kp_to[i];
                    return 3;
                }
                return 0;
            }
    }
    if (mods & NT_MOD_CTRL) {
        if (c < 0x20)
            return nt_key(t, NT_KEY_CHAR, c0 < 0x80 && ctrl_char(c0) >= 0 ? c0 : c + 0x40,
                          mods & ~NT_MOD_SHIFT, buf, size);
        return nt_key(t, NT_KEY_CHAR, c0, mods & ~NT_MOD_SHIFT, buf, size);
    }
    if (mods & NT_MOD_META) {
        /* Alternate as Meta: ESC plus the character without Alternate (but with Shift). */
        if (c0 >= 'a' && c0 <= 'z' && (mods & NT_MOD_SHIFT))
            c0 = c0 - 'a' + 'A';
        return nt_key(t, NT_KEY_CHAR, c0, NT_MOD_META, buf, size);
    }
    return nt_key(t, NT_KEY_CHAR, c, 0, buf, size);
}

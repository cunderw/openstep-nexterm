/*
 * ntparse.c: the VT/xterm parser. A VT500 state machine (after Paul Williams)
 * with a UTF-8 decoder in the ground state. Bytes 0x80..0x9F are not C1
 * controls: the stream is UTF-8. Unknown sequences are consumed to their end
 * and never print.
 */
#include "ntint.h"

#define HAS(t, m) (((t)->modes & NT_M(m)) != 0)

void nt__parser_reset(nt_term *t)
{
    t->state = NT_S_GROUND;
    t->nparams = 0;
    t->param_open = 0;
    t->priv = 0;
    t->ninter = 0;
    t->nstr = 0;
    t->str_overflow = 0;
    t->u_need = 0;
    t->u_have = 0;
}

static void clear_seq(nt_term *t)
{
    t->nparams = 0;
    t->param_open = 0;
    t->priv = 0;
    t->ninter = 0;
    t->params[0] = 0;
    t->sub[0] = 0;
}

/* Parameter i, or def when it is missing or 0. */
static int P(nt_term *t, int i, int def)
{
    if (i < t->nparams && t->params[i] > 0)
        return t->params[i];
    return def;
}

/* Parameter i, or def only when it is missing (0 stays 0). */
static int P0(nt_term *t, int i, int def)
{
    if (i < t->nparams)
        return t->params[i];
    return def;
}

static void param_byte(nt_term *t, int b)
{
    if (b >= '0' && b <= '9') {
        if (t->nparams == 0) {
            t->nparams = 1;
            t->params[0] = 0;
            t->sub[0] = 0;
        }
        if (t->params[t->nparams - 1] < 100000)
            t->params[t->nparams - 1] = t->params[t->nparams - 1] * 10 + (b - '0');
    } else {
        /* ';' or ':' */
        if (t->nparams == 0) {
            t->nparams = 1;
            t->params[0] = 0;
            t->sub[0] = 0;
        }
        if (t->nparams < NT_MAX_PARAMS) {
            t->params[t->nparams] = 0;
            t->sub[t->nparams] = (unsigned char)(b == ':');
            t->nparams++;
        }
    }
    t->param_open = 1;
}

static void collect(nt_term *t, int b)
{
    if (t->ninter < 2)
        t->inter[t->ninter] = (char)b;
    t->ninter++;
}

/* ------------------------------------------------------------ C0 */

static void execute(nt_term *t, int b)
{
    switch (b) {
    case 0x07:
        t->events |= NT_EV_BELL;
        break;
    case 0x08:
        if (t->pending)
            t->pending = 0;
        if (t->cx > 0)
            t->cx--;
        break;
    case 0x09:
        nt__tab(t, 1);
        break;
    case 0x0A: case 0x0B: case 0x0C:
        nt__newline(t);
        break;
    case 0x0D:
        t->cx = 0;
        t->pending = 0;
        break;
    case 0x0E:
        t->gl = 1;
        break;
    case 0x0F:
        t->gl = 0;
        break;
    default:
        break;
    }
}

/* ------------------------------------------------------------ ESC */

static void esc_dispatch(nt_term *t, int b)
{
    if (t->ninter == 0) {
        switch (b) {
        case '7': nt__save_cursor(t); break;
        case '8': nt__restore_cursor(t); break;
        case 'D': nt__index(t); break;
        case 'E': nt__index(t); t->cx = 0; break;
        case 'H': t->tabs[t->cx] = 1; break;
        case 'M': nt__rindex(t); break;
        case 'c': nt_reset(t); break;
        case '=': nt__set_mode(t, NT_MODE_APP_KEYPAD, 1); break;
        case '>': nt__set_mode(t, NT_MODE_APP_KEYPAD, 0); break;
        case 'Z': nt__reply_str(t, "\033[?62;22c"); break;
        default: break;
        }
        return;
    }
    if (t->ninter == 1) {
        switch (t->inter[0]) {
        case '(':
            t->g0 = (b == '0') ? 1 : 0;
            break;
        case ')':
            t->g1 = (b == '0') ? 1 : 0;
            break;
        case '#':
            if (b == '8')
                nt__decaln(t);
            break;
        default:
            break;
        }
    }
}

/* ------------------------------------------------------------ SGR */

/* Read an extended colour at params[*i] (the 38/48/58 itself). Returns 1 and sets *c when valid. */
static int ext_color(nt_term *t, int *i, unsigned int *c)
{
    int j = *i, n, k, ok = 0;
    int v[6];

    if (j + 1 < t->nparams && t->sub[j + 1]) {
        /* colon form: 38:5:N or 38:2:R:G:B or 38:2:CS:R:G:B */
        n = 0;
        for (k = j + 1; k < t->nparams && t->sub[k] && n < 6; k++)
            v[n++] = t->params[k];
        while (k < t->nparams && t->sub[k])
            k++;
        *i = k - 1;
        if (n >= 2 && v[0] == 5) {
            *c = NT_COLOR_INDEX(v[1]);
            ok = v[1] <= 255;
        } else if (n >= 4 && v[0] == 2) {
            if (n >= 5) {
                *c = NT_COLOR_RGB(v[2], v[3], v[4]);
            } else {
                *c = NT_COLOR_RGB(v[1], v[2], v[3]);
            }
            ok = 1;
        }
        return ok;
    }
    if (j + 1 >= t->nparams)
        return 0;
    if (t->params[j + 1] == 5) {
        if (j + 2 >= t->nparams) {
            *i = t->nparams - 1;
            return 0;
        }
        *i = j + 2;
        *c = NT_COLOR_INDEX(t->params[j + 2]);
        return t->params[j + 2] <= 255;
    }
    if (t->params[j + 1] == 2) {
        if (j + 4 >= t->nparams) {
            *i = t->nparams - 1;
            return 0;
        }
        *i = j + 4;
        *c = NT_COLOR_RGB(t->params[j + 2], t->params[j + 3], t->params[j + 4]);
        return 1;
    }
    *i = j + 1;
    return 0;
}

void nt__sgr(nt_term *t)
{
    int i, p;
    unsigned int c;
    nt_cell *pen = &t->pen;

    if (t->nparams == 0) {
        pen->fg = pen->bg = NT_COLOR_DEFAULT;
        pen->attr = 0;
        return;
    }
    for (i = 0; i < t->nparams; i++) {
        p = t->params[i];
        if (p == 4 && i + 1 < t->nparams && t->sub[i + 1]) {
            /* 4:0 off, 4:2 double, 4:1 and 4:3..5 single */
            i++;
            pen->attr &= ~(NT_ATTR_UNDERLINE | NT_ATTR_DUNDERLINE);
            if (t->params[i] == 2)
                pen->attr |= NT_ATTR_DUNDERLINE;
            else if (t->params[i] != 0)
                pen->attr |= NT_ATTR_UNDERLINE;
            while (i + 1 < t->nparams && t->sub[i + 1])
                i++;
            continue;
        }
        switch (p) {
        case 0: pen->fg = pen->bg = NT_COLOR_DEFAULT; pen->attr = 0; break;
        case 1: pen->attr |= NT_ATTR_BOLD; break;
        case 2: pen->attr |= NT_ATTR_FAINT; break;
        case 3: pen->attr |= NT_ATTR_ITALIC; break;
        case 4: pen->attr |= NT_ATTR_UNDERLINE; break;
        case 5: case 6: pen->attr |= NT_ATTR_BLINK; break;
        case 7: pen->attr |= NT_ATTR_INVERSE; break;
        case 8: pen->attr |= NT_ATTR_INVISIBLE; break;
        case 9: pen->attr |= NT_ATTR_STRIKE; break;
        case 21: pen->attr |= NT_ATTR_DUNDERLINE; break;
        case 22: pen->attr &= ~(NT_ATTR_BOLD | NT_ATTR_FAINT); break;
        case 23: pen->attr &= ~NT_ATTR_ITALIC; break;
        case 24: pen->attr &= ~(NT_ATTR_UNDERLINE | NT_ATTR_DUNDERLINE); break;
        case 25: pen->attr &= ~NT_ATTR_BLINK; break;
        case 27: pen->attr &= ~NT_ATTR_INVERSE; break;
        case 28: pen->attr &= ~NT_ATTR_INVISIBLE; break;
        case 29: pen->attr &= ~NT_ATTR_STRIKE; break;
        case 38:
            if (ext_color(t, &i, &c))
                pen->fg = c;
            break;
        case 39: pen->fg = NT_COLOR_DEFAULT; break;
        case 48:
            if (ext_color(t, &i, &c))
                pen->bg = c;
            break;
        case 49: pen->bg = NT_COLOR_DEFAULT; break;
        case 58:
            ext_color(t, &i, &c);   /* underline colour: not drawn in M1 */
            break;
        default:
            if (p >= 30 && p <= 37)
                pen->fg = NT_COLOR_INDEX(p - 30);
            else if (p >= 40 && p <= 47)
                pen->bg = NT_COLOR_INDEX(p - 40);
            else if (p >= 90 && p <= 97)
                pen->fg = NT_COLOR_INDEX(p - 90 + 8);
            else if (p >= 100 && p <= 107)
                pen->bg = NT_COLOR_INDEX(p - 100 + 8);
            break;
        }
        /* Skip sub-parameters of anything we did not read. */
        while (i + 1 < t->nparams && t->sub[i + 1])
            i++;
    }
}

/* ------------------------------------------------------------ DEC modes */

static void dec_mode(nt_term *t, int m, int on)
{
    switch (m) {
    case 1: nt__set_mode(t, NT_MODE_APP_CURSOR, on); break;
    case 5: nt__set_mode(t, NT_MODE_REVERSE, on); break;
    case 6:
        nt__set_mode(t, NT_MODE_ORIGIN, on);
        nt__goto_origin(t, 0, 0);
        break;
    case 7:
        nt__set_mode(t, NT_MODE_AUTOWRAP, on);
        if (!on)
            t->pending = 0;
        break;
    case 9: nt__set_mode(t, NT_MODE_MOUSE_X10, on); break;
    case 12: t->blink12 = on; break;
    case 25: nt__set_mode(t, NT_MODE_CURSOR_VIS, on); break;
    case 47: nt__alt_screen(t, on, 0, 0); break;
    case 1047: nt__alt_screen(t, on, !on, 0); break;
    case 1048:
        if (on)
            nt__save_cursor(t);
        else
            nt__restore_cursor(t);
        break;
    case 1049: nt__alt_screen(t, on, on, 1); break;
    case 1000: nt__set_mode(t, NT_MODE_MOUSE_BUTTON, on); break;
    case 1002: nt__set_mode(t, NT_MODE_MOUSE_DRAG, on); break;
    case 1003: nt__set_mode(t, NT_MODE_MOUSE_ANY, on); break;
    case 1004: nt__set_mode(t, NT_MODE_FOCUS, on); break;
    case 1005: nt__set_mode(t, NT_MODE_MOUSE_UTF8, on); break;
    case 1006: nt__set_mode(t, NT_MODE_MOUSE_SGR, on); break;
    case 2004: nt__set_mode(t, NT_MODE_BRACKET_PASTE, on); break;
    case 2026: nt__set_mode(t, NT_MODE_SYNC, on); break;
    default: break;
    }
}

static void ansi_mode(nt_term *t, int m, int on)
{
    if (m == 4)
        nt__set_mode(t, NT_MODE_INSERT, on);
    else if (m == 20)
        nt__set_mode(t, NT_MODE_NEWLINE, on);
}

/* ------------------------------------------------------------ CSI */

static void csi_dispatch(nt_term *t, int f)
{
    int i, n, top, bot;

    if (t->ninter > 1)
        return;
    if (t->ninter == 1) {
        if (t->inter[0] == ' ' && f == 'q' && !t->priv) {
            n = P0(t, 0, 0);
            if (n >= 0 && n <= 6) {
                t->cursor_shape = n;
                t->events |= NT_EV_MODES;
            }
        } else if (t->inter[0] == '!' && f == 'p' && !t->priv) {
            nt__soft_reset(t);
        } else if (t->inter[0] == '$' && f == 'p') {
            nt__csi_query(t, f);
        }
        return;
    }
    if (t->priv == '?') {
        switch (f) {
        case 'h': case 'l':
            for (i = 0; i < t->nparams; i++)
                dec_mode(t, t->params[i], f == 'h');
            break;
        case 'J': nt__erase_display(t, P0(t, 0, 0)); break;
        case 'K': nt__erase_line(t, P0(t, 0, 0)); break;
        case 'n': nt__csi_query(t, f); break;
        default: break;   /* ?m XTQMODKEYS, ?u kitty query, ?s ?r: no reply */
        }
        return;
    }
    if (t->priv == '>') {
        if (f == 'c' || f == 'q')
            nt__csi_query(t, f);
        return;
    }
    if (t->priv)
        return;     /* '<' and '=' forms (kitty keyboard, DA3): ignore */
    switch (f) {
    case '@': nt__insert_cells(t, P(t, 0, 1)); break;
    case 'A':
        n = P(t, 0, 1);
        top = t->cy >= t->top ? t->top : 0;
        nt__goto(t, t->cx, t->cy - n < top ? top : t->cy - n);
        break;
    case 'B': case 'e':
        n = P(t, 0, 1);
        bot = t->cy <= t->bot ? t->bot : t->rows - 1;
        nt__goto(t, t->cx, t->cy + n > bot ? bot : t->cy + n);
        break;
    case 'C': case 'a':
        nt__goto(t, t->cx + P(t, 0, 1), t->cy);
        break;
    case 'D':
        n = t->cx - P(t, 0, 1);
        nt__goto(t, n, t->cy);
        break;
    case 'E':
        n = P(t, 0, 1);
        bot = t->cy <= t->bot ? t->bot : t->rows - 1;
        nt__goto(t, 0, t->cy + n > bot ? bot : t->cy + n);
        break;
    case 'F':
        n = P(t, 0, 1);
        top = t->cy >= t->top ? t->top : 0;
        nt__goto(t, 0, t->cy - n < top ? top : t->cy - n);
        break;
    case 'G': case '`':
        nt__goto(t, P(t, 0, 1) - 1, t->cy);
        break;
    case 'H': case 'f':
        nt__goto_origin(t, P(t, 1, 1) - 1, P(t, 0, 1) - 1);
        break;
    case 'I': nt__tab(t, P(t, 0, 1)); break;
    case 'J': nt__erase_display(t, P0(t, 0, 0)); break;
    case 'K': nt__erase_line(t, P0(t, 0, 0)); break;
    case 'L': nt__insert_lines(t, P(t, 0, 1)); break;
    case 'M': nt__delete_lines(t, P(t, 0, 1)); break;
    case 'P': nt__delete_cells(t, P(t, 0, 1)); break;
    case 'S': nt__scroll_up(t, t->top, t->bot, P(t, 0, 1)); break;
    case 'T':
        if (t->nparams <= 1)
            nt__scroll_down(t, t->top, t->bot, P(t, 0, 1));
        break;
    case 'X':
        n = P(t, 0, 1);
        nt__erase_cells(t, t->cy, t->cx, t->cx + n - 1);
        t->pending = 0;
        break;
    case 'Z': nt__backtab(t, P(t, 0, 1)); break;
    case 'b':
        if (t->last_w > 0) {
            n = P(t, 0, 1);
            if (n > t->cols * t->rows)
                n = t->cols * t->rows;
            while (n-- > 0)
                nt__print(t, t->last_ch);
        }
        break;
    case 'c': case 'n': case 't':
        nt__csi_query(t, f);
        break;
    case 'd':
        nt__goto_origin(t, t->cx, P(t, 0, 1) - 1);
        break;
    case 'g':
        n = P0(t, 0, 0);
        if (n == 0)
            t->tabs[t->cx] = 0;
        else if (n == 3)
            for (i = 0; i < t->cols; i++)
                t->tabs[i] = 0;
        break;
    case 'h': case 'l':
        for (i = 0; i < t->nparams; i++)
            ansi_mode(t, t->params[i], f == 'h');
        break;
    case 'm': nt__sgr(t); break;
    case 'r':
        top = P(t, 0, 1) - 1;
        bot = P(t, 1, t->rows) - 1;
        if (bot >= t->rows)
            bot = t->rows - 1;
        if (top < bot) {
            t->top = top;
            t->bot = bot;
            nt__goto_origin(t, 0, 0);
        }
        break;
    case 's': nt__save_cursor(t); break;
    case 'u': nt__restore_cursor(t); break;
    default: break;
    }
}

/* ------------------------------------------------------------ strings */

static void str_start(nt_term *t, int kind)
{
    t->str_kind = kind;
    t->nstr = 0;
    t->str_overflow = 0;
}

static void str_put(nt_term *t, int b)
{
    if (t->nstr < NT_STR_MAX - 1)
        t->str[t->nstr++] = (char)b;
    else
        t->str_overflow = 1;
}

static void str_end(nt_term *t, int bel)
{
    t->str[t->nstr] = 0;
    if (t->str_kind == ']' && !t->str_overflow)
        nt__osc(t, bel);
    t->nstr = 0;
}

/* ------------------------------------------------------------ feed */

static void enter_esc(nt_term *t)
{
    t->state = NT_S_ESC;
    clear_seq(t);
}

static void ground_byte(nt_term *t, int b)
{
    unsigned int cp;

    if (t->u_need) {
        if ((b & 0xC0) == 0x80) {
            t->u_cp = (t->u_cp << 6) | (unsigned int)(b & 0x3F);
            if (++t->u_have == t->u_need) {
                cp = t->u_cp;
                t->u_need = 0;
                if (cp < t->u_min || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF))
                    cp = 0xFFFD;
                nt__print(t, cp);
            }
            return;
        }
        t->u_need = 0;
        nt__print(t, 0xFFFD);
    }
    if (b < 0x20) {
        execute(t, b);
    } else if (b < 0x7F) {
        nt__print(t, (unsigned int)b);
    } else if (b == 0x7F) {
        /* DEL: ignore */
    } else if ((b & 0xE0) == 0xC0) {
        t->u_need = 1; t->u_have = 0; t->u_cp = (unsigned int)(b & 0x1F); t->u_min = 0x80;
    } else if ((b & 0xF0) == 0xE0) {
        t->u_need = 2; t->u_have = 0; t->u_cp = (unsigned int)(b & 0x0F); t->u_min = 0x800;
    } else if ((b & 0xF8) == 0xF0) {
        t->u_need = 3; t->u_have = 0; t->u_cp = (unsigned int)(b & 0x07); t->u_min = 0x10000;
    } else {
        nt__print(t, 0xFFFD);
    }
}

void nt_feed(nt_term *t, const char *buf, int len)
{
    int i, b;

    for (i = 0; i < len; i++) {
        b = (unsigned char)buf[i];
        if (t->state == NT_S_GROUND) {
            if (b == 0x1B) {
                if (t->u_need) {
                    t->u_need = 0;
                    nt__print(t, 0xFFFD);
                }
                enter_esc(t);
            } else {
                ground_byte(t, b);
            }
            continue;
        }
        /* "anywhere" transitions */
        if (b == 0x18 || b == 0x1A) {
            if (t->state == NT_S_OSC || t->state == NT_S_STR || t->state == NT_S_STR_ESC ||
                t->state == NT_S_DCS_PASS)
                t->nstr = 0;
            t->state = NT_S_GROUND;
            continue;
        }
        switch (t->state) {
        case NT_S_ESC:
            if (b == 0x1B) { enter_esc(t); }
            else if (b < 0x20) { execute(t, b); }
            else if (b < 0x30) { collect(t, b); t->state = NT_S_ESC_INTER; }
            else if (b == '[') { clear_seq(t); t->state = NT_S_CSI_ENTRY; }
            else if (b == ']') { str_start(t, ']'); t->state = NT_S_OSC; }
            else if (b == 'P') { clear_seq(t); t->state = NT_S_DCS_ENTRY; }
            else if (b == 'X' || b == '^' || b == '_') { str_start(t, b); t->state = NT_S_STR; }
            else if (b < 0x7F) { esc_dispatch(t, b); t->state = NT_S_GROUND; }
            break;
        case NT_S_ESC_INTER:
            if (b == 0x1B) { enter_esc(t); }
            else if (b < 0x20) { execute(t, b); }
            else if (b < 0x30) { collect(t, b); }
            else if (b < 0x7F) { esc_dispatch(t, b); t->state = NT_S_GROUND; }
            break;
        case NT_S_CSI_ENTRY:
        case NT_S_CSI_PARAM:
            if (b == 0x1B) { enter_esc(t); }
            else if (b < 0x20) { execute(t, b); }
            else if (b < 0x30) { collect(t, b); t->state = NT_S_CSI_INTER; }
            else if (b <= 0x3B) { param_byte(t, b); t->state = NT_S_CSI_PARAM; }
            else if (b <= 0x3F) {
                if (t->state == NT_S_CSI_ENTRY) { t->priv = (char)b; t->state = NT_S_CSI_PARAM; }
                else t->state = NT_S_CSI_IGNORE;
            }
            else if (b < 0x7F) { csi_dispatch(t, b); t->state = NT_S_GROUND; }
            break;
        case NT_S_CSI_INTER:
            if (b == 0x1B) { enter_esc(t); }
            else if (b < 0x20) { execute(t, b); }
            else if (b < 0x30) { collect(t, b); }
            else if (b < 0x40) { t->state = NT_S_CSI_IGNORE; }
            else if (b < 0x7F) { csi_dispatch(t, b); t->state = NT_S_GROUND; }
            break;
        case NT_S_CSI_IGNORE:
            if (b == 0x1B) { enter_esc(t); }
            else if (b < 0x20) { execute(t, b); }
            else if (b >= 0x40 && b < 0x7F) { t->state = NT_S_GROUND; }
            break;
        case NT_S_DCS_ENTRY:
        case NT_S_DCS_PARAM:
        case NT_S_DCS_INTER:
            if (b == 0x1B) { str_start(t, 'P'); t->state = NT_S_STR_ESC; }
            else if (b < 0x20) { /* ignore */ }
            else if (b < 0x30) { collect(t, b); t->state = NT_S_DCS_INTER; }
            else if (b <= 0x3F) {
                if (t->state == NT_S_DCS_INTER) t->state = NT_S_DCS_IGNORE;
                else if (b <= 0x3B) { param_byte(t, b); t->state = NT_S_DCS_PARAM; }
                else if (t->state == NT_S_DCS_ENTRY) { t->priv = (char)b; t->state = NT_S_DCS_PARAM; }
                else t->state = NT_S_DCS_IGNORE;
            }
            else if (b < 0x7F) { str_start(t, 'P'); t->state = NT_S_DCS_PASS; }
            break;
        case NT_S_DCS_PASS:
        case NT_S_DCS_IGNORE:
        case NT_S_STR:
            if (b == 0x1B) {
                if (t->state != NT_S_STR)
                    str_start(t, 'P');
                t->state = NT_S_STR_ESC;
            }
            break;
        case NT_S_OSC:
            if (b == 0x07) { str_end(t, 1); t->state = NT_S_GROUND; }
            else if (b == 0x1B) { t->state = NT_S_STR_ESC; }
            else if (b >= 0x20) { str_put(t, b); }
            break;
        case NT_S_STR_ESC:
            if (b == '\\') {
                str_end(t, 0);
                t->state = NT_S_GROUND;
            } else {
                /* ESC without '\': the string ends unfinished; this ESC starts a new sequence. */
                t->nstr = 0;
                enter_esc(t);
                i--;
            }
            break;
        default:
            t->state = NT_S_GROUND;
            break;
        }
    }
}

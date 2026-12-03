/*
 * nt.h: the NeXTerm core API.
 *
 * The core is C89. It uses no AppKit, no Foundation and no stdio.
 * It never calls read() or write(). The front end gives it bytes from the pty
 * (nt_feed) and takes reply bytes from it (nt_reply) to write to the pty.
 *
 * Rules for this header: guest cc (gcc 2.7.2.1) includes it from .c and .m files.
 * So: no // comments, no inline, no long long, no C99 types, and no parameter
 * names "in", "out", "id", "self" or "class".
 *
 * Coordinates are 0-based. x is the column, y is the row. Row 0 is the top row.
 */
#ifndef NT_H
#define NT_H

#define NT_VERSION "0.1"

typedef struct nt_term nt_term;

/* ---------------------------------------------------------------- cells */

/*
 * Colour value (32 bits, in an unsigned int):
 *   NT_COLOR_DEFAULT        the theme foreground or background
 *   NT_COLOR_INDEX(n)       palette entry n, 0..255
 *   NT_COLOR_RGB(r,g,b)     truecolor
 * Use nt_rgb() to get the colour to draw.
 */
#define NT_COLOR_DEFAULT      0x02000000U
#define NT_COLOR_INDEX(n)     ((unsigned int)(n) & 0xFFU)
#define NT_COLOR_RGB(r, g, b) (0x01000000U | (((unsigned int)(r) & 0xFFU) << 16) | \
                               (((unsigned int)(g) & 0xFFU) << 8) | ((unsigned int)(b) & 0xFFU))
#define NT_COLOR_IS_DEFAULT(c) (((c) & 0xFF000000U) == NT_COLOR_DEFAULT)
#define NT_COLOR_IS_RGB(c)     (((c) & 0xFF000000U) == 0x01000000U)
#define NT_COLOR_IS_INDEX(c)   (((c) & 0xFF000000U) == 0)

/* Cell attribute bits (nt_cell.attr). */
#define NT_ATTR_BOLD       0x0001
#define NT_ATTR_FAINT      0x0002
#define NT_ATTR_ITALIC     0x0004
#define NT_ATTR_UNDERLINE  0x0008
#define NT_ATTR_BLINK      0x0010
#define NT_ATTR_INVERSE    0x0020
#define NT_ATTR_INVISIBLE  0x0040
#define NT_ATTR_STRIKE     0x0080
#define NT_ATTR_DUNDERLINE 0x0100   /* double underline (SGR 21, 4:2) */

/*
 * One screen cell (16 bytes).
 *   ch     Unicode code point. 0 means an empty cell: draw a space.
 *   width  1 for a normal cell, 2 for the left half of a wide character,
 *          0 for the right half of a wide character (draw nothing there;
 *          the left half covers two cells).
 *   fg,bg  colour values (see above). INVERSE is NOT applied here: the
 *          front end swaps fg and bg for NT_ATTR_INVERSE.
 */
typedef struct nt_cell {
    unsigned int ch;
    unsigned int fg;
    unsigned int bg;
    unsigned short attr;
    unsigned char width;
    unsigned char spare;
} nt_cell;

/* ------------------------------------------------------------ lifecycle */

/* Make a terminal of cols x rows. Returns 0 when memory runs out. */
nt_term *nt_new(int cols, int rows);
void nt_free(nt_term *t);

/*
 * Change the size. No reflow (xterm does not reflow). When the rows shrink
 * and the cursor would fall off the bottom, the main screen moves top lines
 * into the scrollback first. Returns 0 on success, -1 when memory runs out
 * (the old size then stays). Marks every row dirty.
 */
int nt_resize(nt_term *t, int cols, int rows);
int nt_cols(nt_term *t);
int nt_rows(nt_term *t);

/* Full reset (RIS). */
void nt_reset(nt_term *t);

/* --------------------------------------------------------------- input */

/* Give the core bytes that the child wrote to the pty. Any length, any split. */
void nt_feed(nt_term *t, const char *buf, int len);

/* ------------------------------------------------------------- replies */

/*
 * Reply queue: answers to queries (DA1, DA2, DSR 5n/6n, DECRQM, XTVERSION,
 * OSC 4/10/11/12 colour queries) and focus reports. Write these bytes to the pty.
 * nt_reply copies at most size bytes into buf, removes them from the queue,
 * and returns the count. nt_reply_pending returns the bytes still queued.
 */
int nt_reply(nt_term *t, char *buf, int size);
int nt_reply_pending(nt_term *t);

/* Window focus changed. Queues CSI I or CSI O when mode 1004 is set. */
void nt_focus(nt_term *t, int focused);

/* ------------------------------------------------------- screen access */

/*
 * The visible row y of the active screen (main or alternate): nt_cols() cells.
 * The pointer stays valid until the next nt_feed, nt_resize or nt_reset.
 */
const nt_cell *nt_row(nt_term *t, int y);

/* Nonzero when row y continues on row y+1 (the line wrapped there). */
int nt_row_wrapped(nt_term *t, int y);

/*
 * Damage tracking.
 * nt_dirty(t, y) is nonzero when the front end must draw row y again since
 * the last nt_clear_dirty(). This includes cursor damage: when the cursor
 * moves, hides, shows or changes shape, the row where it was last drawn and
 * the row where it is now are dirty. So the front end draws the cursor only
 * on dirty rows and never erases it by itself.
 *
 * nt_take_scroll: call it first in a frame. When it returns n != 0, the rows
 * top..bottom (inclusive) scrolled by n lines since the last nt_clear_dirty:
 * n > 0 means the content moved UP n lines, n < 0 means DOWN. Copy the
 * pixels of the region by n lines (NSCopyBits), then draw every dirty row.
 * The dirty flags already follow the moved content. When it returns 0, there
 * is nothing to copy; if the scroll was too large or mixed regions, every row
 * is already dirty. Scrolls are always full width.
 *
 * nt_clear_dirty: call it after the frame is drawn. It also records the
 * cursor position as drawn.
 */
int nt_dirty(nt_term *t, int y);
int nt_take_scroll(nt_term *t, int *top, int *bottom);
void nt_clear_dirty(nt_term *t);
void nt_mark_all_dirty(nt_term *t);

/* --------------------------------------------------------- cursor, modes */

/*
 * Cursor position. With a pending wrap (a character went into the last
 * column), x is cols-1. Returns the visibility (mode ?25), 1 or 0.
 */
int nt_cursor(nt_term *t, int *x, int *y);

/* Cursor style from DECSCUSR (CSI Ps SP q). */
#define NT_CURSOR_BLOCK     0
#define NT_CURSOR_UNDERLINE 1
#define NT_CURSOR_BAR       2
int nt_cursor_shape(nt_term *t);   /* NT_CURSOR_* */
int nt_cursor_blink(nt_term *t);   /* 1 when the style asks for blink (DECSCUSR 0,1,3,5 or ?12) */

/* Modes for nt_mode(). */
#define NT_MODE_APP_CURSOR    1     /* ?1    DECCKM */
#define NT_MODE_REVERSE       2     /* ?5    DECSCNM: draw the whole screen inverse */
#define NT_MODE_ORIGIN        3     /* ?6    DECOM */
#define NT_MODE_AUTOWRAP      4     /* ?7    DECAWM */
#define NT_MODE_CURSOR_VIS    5     /* ?25   DECTCEM */
#define NT_MODE_ALT_SCREEN    6     /* ?47, ?1047, ?1049: the alternate screen is active */
#define NT_MODE_MOUSE_X10     7     /* ?9 */
#define NT_MODE_MOUSE_BUTTON  8     /* ?1000 */
#define NT_MODE_MOUSE_DRAG    9     /* ?1002 */
#define NT_MODE_MOUSE_ANY     10    /* ?1003 */
#define NT_MODE_FOCUS         11    /* ?1004 */
#define NT_MODE_MOUSE_UTF8    12    /* ?1005 */
#define NT_MODE_MOUSE_SGR     13    /* ?1006 */
#define NT_MODE_BRACKET_PASTE 14    /* ?2004 */
#define NT_MODE_SYNC          15    /* ?2026 synchronized output */
#define NT_MODE_APP_KEYPAD    16    /* ESC = / ESC > (DECKPAM / DECKPNM) */
#define NT_MODE_INSERT        17    /* SM 4 (IRM) */
#define NT_MODE_NEWLINE       18    /* SM 20 (LNM): Return sends CR LF */
int nt_mode(nt_term *t, int mode);

/*
 * Mode 2026: the core only keeps the mode bit. The front end owns the timer:
 * while nt_mode(t, NT_MODE_SYNC) is set, it holds the redraw, but for 150 ms
 * at most from the first held frame.
 */

/* --------------------------------------------------------------- events */

#define NT_EV_TITLE   0x01   /* OSC 0/2 or a title pop changed nt_title() */
#define NT_EV_BELL    0x02   /* BEL outside a string */
#define NT_EV_NOTIFY  0x04   /* OSC 9 notification: text in nt_notify_text() */
#define NT_EV_MODES   0x08   /* a mode in nt_mode() changed */
#define NT_EV_COLORS  0x10   /* OSC 4/10/11/12/104/110/111 changed colours: redraw all */
/* Returns the events since the last call and clears them. */
unsigned int nt_take_events(nt_term *t);

const char *nt_title(nt_term *t);        /* UTF-8, never 0 */
const char *nt_notify_text(nt_term *t);  /* UTF-8, never 0 */

/* --------------------------------------------------------------- colours */

/*
 * Theme colours, as 0xRRGGBB. nt_new sets the xterm defaults: palette 0..15
 * as xterm, 16..231 the 6x6x6 cube, 232..255 the grey ramp; foreground and
 * cursor 0xE5E5E5, background 0x000000. OSC 10/11/12 queries answer with
 * these values, and OSC 4/10/11/12 can change them.
 */
void nt_set_palette(nt_term *t, int index, unsigned int rgb);
void nt_set_default_colors(nt_term *t, unsigned int fg, unsigned int bg, unsigned int cursor);
/* The colour to draw for a colour value. is_fg picks the default for NT_COLOR_DEFAULT. */
unsigned int nt_rgb(nt_term *t, unsigned int color, int is_fg);
unsigned int nt_cursor_rgb(nt_term *t);

/* ------------------------------------------------------------- scrollback */

/* Lines kept above the main screen. Default 1000. 0 turns it off. */
int nt_set_history(nt_term *t, int lines);
int nt_history_count(nt_term *t);
/*
 * Line i of the scrollback: 0 is the oldest, nt_history_count()-1 the newest
 * (the one just above row 0). *ncells gets its cell count (the width when it
 * scrolled off). The pointer stays valid until the next nt_feed or nt_resize.
 */
const nt_cell *nt_history_row(nt_term *t, int i, int *ncells);

/* ----------------------------------------------------------- key encoder */

/* Keys for nt_key(). */
#define NT_KEY_CHAR      0    /* a text character: ch holds it */
#define NT_KEY_UP        1
#define NT_KEY_DOWN      2
#define NT_KEY_RIGHT     3
#define NT_KEY_LEFT      4
#define NT_KEY_HOME      5
#define NT_KEY_END       6
#define NT_KEY_PGUP      7
#define NT_KEY_PGDN      8
#define NT_KEY_INSERT    9
#define NT_KEY_DELETE    10   /* forward delete */
#define NT_KEY_BACKSPACE 11
#define NT_KEY_TAB       12
#define NT_KEY_BACKTAB   13
#define NT_KEY_RETURN    14
#define NT_KEY_KP_ENTER  15
#define NT_KEY_ESCAPE    16
#define NT_KEY_F1        21   /* F1..F20 are NT_KEY_F1 + 0..19 */

/* Modifier bits for nt_key(). */
#define NT_MOD_SHIFT 1
#define NT_MOD_META  2        /* Alternate used as Meta: ESC prefix */
#define NT_MOD_CTRL  4

/*
 * Encode one key press as the bytes to write to the pty.
 * Writes at most size bytes to buf and returns the count (0: send nothing).
 * The result depends on NT_MODE_APP_CURSOR, NT_MODE_APP_KEYPAD and NT_MODE_NEWLINE.
 */
int nt_key(nt_term *t, int key, unsigned int ch, int mods, char *buf, int size);

/*
 * Encode an OPENSTEP keyDown: event characters, charactersIgnoringModifiers
 * (UTF-16 units) and modifierFlags. alt_is_meta: the Alternate key sends ESC
 * plus the unmodified character. Handles the facts in test/KEYS.txt:
 * U+F700.. function keys, keypad Enter (0x03 with NSNumericPadKeyMask),
 * Shift-Tab as 0x19, Backspace 0x7F, and Control-2/6// which OPENSTEP does
 * not convert. Returns the byte count written to buf (at most size).
 */
#define NT_NS_SHIFT   (1U << 17)
#define NT_NS_CONTROL (1U << 18)
#define NT_NS_ALT     (1U << 19)
#define NT_NS_COMMAND (1U << 20)
#define NT_NS_NUMPAD  (1U << 21)
#define NT_NS_FUNC    (1U << 23)
int nt_key_openstep(nt_term *t, const unsigned short *chars, int nchars,
                    const unsigned short *chars_nomod, int nchars_nomod,
                    unsigned int flags, int alt_is_meta, char *buf, int size);

/* -------------------------------------------------- encodings and width */

/* Columns for a code point: 0, 1 or 2 (Unicode 15.1; -1 for C0/C1 controls). */
int nt_wcwidth(unsigned int cp);

/* Write cp as UTF-8 into buf (at least 4 bytes). Returns the length. */
int nt_utf8_encode(unsigned int cp, char *buf);

/*
 * NeXTSTEP font encoding (the encoding of Courier and Ohlfs in the guest).
 * nt_to_nextstep: the byte for code point cp, or -1 when the encoding has no
 * such character (then draw a glyph path or a box). ASCII maps to itself.
 * nt_from_nextstep: the code point for byte b (0 when the byte is unused).
 */
int nt_to_nextstep(unsigned int cp);
unsigned int nt_from_nextstep(unsigned char b);

/* ----------------------------------------------------------------- dump */

/*
 * Screen dump in the format of the NeXTerm plan (text, UTF-8):
 *   size 80x24 cursor ROW,COL visible|hidden alt=0|1 modes=?1;?7;?25
 *   title TEXT                     (only when the title is not empty)
 *   row 0 |...cols columns...|
 *   attr ROW C0-C1 fg=N|#RRGGBB bg=... bold faint italic underline ...
 * attr lines come only for rows that hold an attribute or colour other
 * than the default; they then cover the whole row, with "default" runs.
 * Writes at most size bytes (with a NUL when it fits) and returns the full
 * length without the NUL, like snprintf.
 */
int nt_dump(nt_term *t, char *buf, int size);

#endif

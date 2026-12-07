/*
 * ntint.h: internal state of the NeXTerm core. Only the core .c files include it.
 */
#ifndef NTINT_H
#define NTINT_H

#include "nt.h"

#define NT_MAX_PARAMS   32
#define NT_STR_MAX      1024    /* OSC string buffer */
#define NT_TITLE_MAX    256
#define NT_TITLE_STACK  10
#define NT_REPLY_MAX    4096
#define NT_HIST_DEFAULT 10000   /* scrollback lines of nt_new */
#define NT_HIST_STEP    1000    /* the ring grows by this many lines when it is full */

/* Parser states (VT500 state machine after Paul Williams). */
enum {
    NT_S_GROUND, NT_S_ESC, NT_S_ESC_INTER, NT_S_CSI_ENTRY, NT_S_CSI_PARAM,
    NT_S_CSI_INTER, NT_S_CSI_IGNORE, NT_S_DCS_ENTRY, NT_S_DCS_PARAM,
    NT_S_DCS_INTER, NT_S_DCS_PASS, NT_S_DCS_IGNORE, NT_S_OSC, NT_S_STR,
    NT_S_STR_ESC
};

/* Internal mode bits (t->modes). The NT_MODE_* numbers index them. */
#define NT_M(m) (1UL << (m))

typedef struct nt_screen {
    nt_cell **row;              /* row pointers, one per row */
    nt_cell *block;             /* all cells of this screen */
    unsigned char *wrap;        /* row y continues on row y+1 */
} nt_screen;

typedef struct nt_saved {
    int x, y, pending;
    nt_cell pen;
    int origin;
    int g0, g1, gl;
    int valid;
} nt_saved;

struct nt_term {
    int cols, rows;
    nt_screen scr[2];
    int alt;                    /* 1: scr[1] is active */
    unsigned char *dirty;       /* one per row */
    unsigned char *tabs;        /* one per column */

    /* cursor and pen */
    int cx, cy, pending;
    nt_cell pen;                /* ch unused; fg, bg, attr */
    nt_saved saved[2];          /* DECSC per screen */
    int top, bot;               /* scroll region, inclusive */
    unsigned long modes;        /* NT_M(NT_MODE_*) */
    int cursor_shape, cursor_blink_style, blink12;
    int def_cursor_shape;       /* NT_CURSOR_* for DECSCUSR 0 and RIS (nt_set_cursor_default) */
    int def_cursor_blink;       /* the blink of ?12 after RIS */
    int g0, g1, gl;             /* charsets: 0 ASCII, 1 DEC special graphics */
    unsigned int last_ch;       /* for REP */
    int last_w;
    int lp_x, lp_y, lp_alt;     /* the last printed cell (lp_y -1: none); a mark joins only it */
    int lp_cx, lp_pending;      /* the cursor that print left; a mark needs it unchanged */

    /* parser */
    int state;
    int params[NT_MAX_PARAMS];
    unsigned char sub[NT_MAX_PARAMS];   /* 1: this param followed a colon */
    int nparams;
    int param_open;             /* a digit or separator was seen */
    char priv;                  /* '?', '>', '<', '=' or 0 */
    char inter[2];
    int ninter;
    int str_kind;               /* ']' OSC, 'P' DCS, 'X' 'Z' '^' '_' others */
    char str[NT_STR_MAX];
    int nstr;
    int str_overflow;
    unsigned int u_cp;          /* UTF-8 decoder */
    int u_need, u_have;
    unsigned int u_min;

    /* titles, events */
    char title[NT_TITLE_MAX];
    char title_stack[NT_TITLE_STACK][NT_TITLE_MAX];
    int ntitle_stack;
    char notify[NT_TITLE_MAX];
    unsigned int events;

    /* reply queue */
    char reply[NT_REPLY_MAX];
    int nreply;

    /* colours */
    unsigned int palette[256];              /* current (OSC 4 changes it) */
    unsigned int def_fg, def_bg, def_cursor;
    unsigned int theme_palette[256];        /* from the front end (OSC 104/110 go back to it) */
    unsigned int theme_fg, theme_bg, theme_cursor;

    /* damage */
    int sc_state;               /* 0 none, 1 scroll pending, 2 invalid (all dirty) */
    int sc_n, sc_top, sc_bot;
    int d_cx, d_cy, d_vis, d_shape;     /* cursor as drawn at the last clear */
    int d_moved;                /* the drawn cursor row moved with a scroll */

    /* scrollback ring */
    nt_cell *hist;              /* hist_cap * hist_w cells */
    int *hist_len;              /* cells used per line */
    int hist_cap, hist_w, hist_head, hist_count;   /* hist_cap: slots allocated now */
    int hist_want;              /* the set length; the ring grows to it in NT_HIST_STEP steps */
    unsigned char *hist_wrap;   /* one per slot: the line continues on the next line */
    unsigned long hist_pushed;  /* net lines into the scrollback (nt_history_pushed) */

    /* selection, in line space (ntselect.c) */
    int sel_on;                 /* 1: a selection exists */
    int sel_unit;               /* NT_SEL_* of nt_sel_start */
    int sel_ax0, sel_al0;       /* anchor span: the unit at the start cell (first cell) */
    int sel_ax1, sel_al1;       /*   ... (last cell) */
    int sel_x0, sel_l0;         /* the selection, first cell (reading order) */
    int sel_x1, sel_l1;         /*   ... last cell, inclusive */

    /* mouse reports (ntmouse.c) */
    int mouse_x, mouse_y;       /* the last reported cell; -1 when none */
    int mouse_btn;              /* the button held down; -1 when none */
};

/* ntutf8.c */
void nt__utf8_reset(nt_term *t);

/* ntscreen.c */
void nt__blank(nt_term *t, nt_cell *c);
void nt__print(nt_term *t, unsigned int cp);
void nt__index(nt_term *t);
void nt__rindex(nt_term *t);
void nt__newline(nt_term *t);
void nt__scroll_up(nt_term *t, int top, int bot, int n);
void nt__scroll_down(nt_term *t, int top, int bot, int n);
void nt__erase_cells(nt_term *t, int y, int x0, int x1);
void nt__erase_display(nt_term *t, int how);
void nt__erase_line(nt_term *t, int how);
void nt__insert_cells(nt_term *t, int n);
void nt__delete_cells(nt_term *t, int n);
void nt__insert_lines(nt_term *t, int n);
void nt__delete_lines(nt_term *t, int n);
void nt__goto(nt_term *t, int x, int y);
void nt__goto_origin(nt_term *t, int x, int y);
void nt__set_mode(nt_term *t, int mode, int on);
void nt__alt_screen(nt_term *t, int on, int clear, int save_cursor);
void nt__save_cursor(nt_term *t);
void nt__restore_cursor(nt_term *t);
void nt__soft_reset(nt_term *t);
void nt__tab(nt_term *t, int n);
void nt__backtab(nt_term *t, int n);
void nt__dirty(nt_term *t, int y);
void nt__decaln(nt_term *t);

/* ntscroll.c */
int nt__hist_alloc(nt_term *t, int cap, int width);
/* wrap: the line continues on the line after it. Pop gives the flag in *wrap (may be 0). */
void nt__hist_push(nt_term *t, const nt_cell *cells, int n, int wrap);
int nt__hist_pop(nt_term *t, nt_cell *cells, int n, int *wrap);
void nt__hist_clear(nt_term *t);

/* ntselect.c (ntscreen.c calls these) */
/*
 * The region top..bot (inclusive) of the active screen scrolled by n lines:
 * n > 0 up, n < 0 down. n is already cut to the region height. pushed: the
 * count of top lines that the scroll gave to the scrollback (0, or n when the
 * main screen scrolled up from row 0). With the history off (cap 0) those
 * lines are lost.
 */
void nt__sel_scrolled(nt_term *t, int top, int bot, int n, int pushed);
/* Clear the selection (resize, RIS, ED 3, alternate screen switch). */
void nt__sel_reset(nt_term *t);
/*
 * Nonzero when cell x of line `line` (cells c, n of them) is in the trailing run of
 * empty cells (ch 0, width 1) of a wrapped line. At wrap time the last cell holds a
 * printed character, except the cell that a wide character left when it did not fit.
 * A wider window (nt_resize) adds empty cells after it. These cells are not text:
 * nt_sel_text, the WORD unit and nt_search pass over them, so the two parts join as
 * printed. A printed space (ch ' ') is text. ntsearch.c uses it.
 */
int nt__wrap_pad_cell(nt_term *t, int line, const nt_cell *c, int n, int x);

/* ntreply.c */
void nt__reply_bytes(nt_term *t, const char *s, int n);
void nt__reply_str(nt_term *t, const char *s);
void nt__default_palette(nt_term *t);
void nt__csi_query(nt_term *t, int final);
void nt__osc(nt_term *t, int bel);

/* ntparse.c */
void nt__parser_reset(nt_term *t);
void nt__sgr(nt_term *t);

/* ntutf8.c helpers for strings */
int nt__fmt_int(char *buf, int v);

#endif

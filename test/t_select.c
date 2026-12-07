/*
 * t_select.c: unit checks for the selection (M2.2).
 *
 * The comment of each check names the naive implementation that it catches.
 * Rules that these checks pin (nt.h has the contract):
 *   - The last selected line gives no "\n" (a selected command line pastes without
 *     running). A "\n" comes only between two lines when the first does not wrap.
 *   - WORD and LINE units follow wrapped lines (nt_line_wrapped), up and down.
 *   - nt_sel_extend after nt_sel_set keeps the whole set range as the anchor.
 *   - Only the core's own moves and clears set NT_EV_SELECTION, not the nt_sel_* calls.
 */
#include <string.h>
#include "tests.h"

/* nt_sel_text must equal want. */
static void text_is(const char *name, nt_term *t, const char *want)
{
    char buf[512];

    nt_sel_text(t, buf, sizeof(buf));
    if (strcmp(buf, want) == 0)
        npass++;
    else
        fail(name, "nt_sel_text", buf, want);
}

/* The selection ends must be (x0, l0) .. (x1, l1). */
static int ends_are(nt_term *t, int x0, int l0, int x1, int l1)
{
    int a = -99, b = -99, c = -99, d = -99;

    return nt_sel_get(t, &a, &b, &c, &d) && a == x0 && b == l0 && c == x1 && d == l1;
}

/* Wide characters: one code point, and a start on the right half covers the character. */
static void sel_wide(void)
{
    nt_term *t = nt_new(10, 3);

    feed(t, "ab\xe4\xb8\x80" "cd");     /* U+4E00 in cells 2 and 3 */
    /* Naive: each cell gives a character, so the right half adds a space ("ab\xe4\xb8\x80 cd"). */
    nt_sel_set(t, 0, 0, 5, 0);
    text_is("sel wide once", t, "ab\xe4\xb8\x80" "cd");
    /* Naive: the right half (ch 0) starts the text, so the wide character is lost (" c"). */
    nt_sel_start(t, 3, 0, NT_SEL_CHAR);
    nt_sel_extend(t, 4, 0);
    text_is("sel start on right half", t, "\xe4\xb8\x80" "c");
    CHECK("sel right half covers the character", ends_are(t, 2, 0, 4, 0) && nt_sel_has(t, 2, 0));
    /* Naive: an end on the left half stops there, so the text depends on the half. */
    nt_sel_start(t, 0, 0, NT_SEL_CHAR);
    nt_sel_extend(t, 2, 0);
    text_is("sel end on left half", t, "ab\xe4\xb8\x80");
    /* A wide character that did not fit in the last column wrapped; the cell it left is not text. */
    feed(t, "\033[2;1Hxxxxxxxxx\xe4\xb8\x80z");
    nt_sel_set(t, 0, 1, 1, 2);
    /* Naive: the left-over last cell gives a space ("xxxxxxxxx \xe4\xb8\x80"). */
    text_is("sel wide wrap edge", t, "xxxxxxxxx\xe4\xb8\x80");
    /* Naive: WORD reads the left-over cell as a blank and stops there ("xxxxxxxxx"). */
    nt_sel_start(t, 3, 1, NT_SEL_WORD);
    text_is("sel word over the wrap edge", t, "xxxxxxxxx\xe4\xb8\x80z");
    CHECK("sel word over the wrap edge ends", ends_are(t, 0, 1, 2, 2));
    nt_sel_start(t, 0, 2, NT_SEL_WORD);
    text_is("sel word over the wrap edge back", t, "xxxxxxxxx\xe4\xb8\x80z");
    /* nt_sel_set ends on a wide character cover both halves in nt_sel_get and nt_sel_has.
       Naive: the raw ends come back (2,0 .. 2,0), so the right half does not draw selected. */
    nt_sel_set(t, 2, 0, 2, 0);
    CHECK("sel set end on left half widens", ends_are(t, 2, 0, 3, 0) && nt_sel_has(t, 3, 0));
    nt_sel_set(t, 3, 0, 4, 0);
    CHECK("sel set start on right half widens", ends_are(t, 2, 0, 4, 0));
    /* Two ends above the oldest line clamp onto one line. Naive: they come out inverted. */
    nt_sel_set(t, 5, -50, 2, -40);
    CHECK("sel set clamp keeps order", ends_are(t, 2, 0, 5, 0));
    nt_free(t);
}

/* Wrapped lines join with no newline; a printed space at the wrap stays. */
static void sel_wrap(void)
{
    nt_term *t = nt_new(80, 5);
    char line[101], want[101];
    int i;

    for (i = 0; i < 100; i++)
        line[i] = (char)('0' + i % 10);
    line[100] = 0;
    feed(t, line);
    /* Naive: a "\n" at each row end (a wrapped 100-column line at 80 columns). */
    nt_sel_set(t, 0, 0, 19, 1);
    text_is("sel 100 columns at 80 joins", t, line);

    /* "foo bar" with the space in the last column of a wrapped row. */
    feed(t, "\033[H\033[2J");
    for (i = 0; i < 76; i++)
        want[i] = 'x';
    memcpy(want + 76, "foo bar", 8);
    feed(t, want);
    /* Naive: trailing blanks are cut at the wrap too, so the text ends "foobar". */
    nt_sel_set(t, 0, 0, 2, 1);
    text_is("sel printed space at a wrap stays", t, want);
    nt_free(t);
}

/* Trailing blanks of each line are cut; the last line gives no "\n". */
static void sel_blanks(void)
{
    nt_term *t = nt_new(10, 3);
    char buf[8];
    int n;

    feed(t, "ab   \r\ncd");
    /* Naive: every cell to the right edge ("ab        \ncd        \n          "). */
    nt_sel_set(t, 0, 0, 9, 2);
    text_is("sel trailing blanks cut", t, "ab\ncd\n");
    nt_sel_set(t, 0, 0, 9, 1);
    text_is("sel last line no newline", t, "ab\ncd");
    /* snprintf rules: the full length back, a NUL in the buffer, size 0 writes nothing. */
    buf[0] = 'Z';
    n = nt_sel_text(t, buf, 0);
    CHECK("sel text size 0", n == 5 && buf[0] == 'Z');
    n = nt_sel_text(t, buf, 4);
    CHECK("sel text short buffer", n == 5 && memcmp(buf, "ab\n", 4) == 0);
    nt_free(t);

    /* Blanks at the end of the selection that do not trail the line stay.
       Naive: every blank at the selection end is cut ("foo bar" 0..3 gives "foo"). */
    t = nt_new(10, 3);
    feed(t, "foo bar");
    nt_sel_set(t, 0, 0, 3, 0);
    text_is("sel end on an inner blank", t, "foo ");
    nt_sel_set(t, 3, 0, 3, 0);
    text_is("sel one inner blank", t, " ");
    nt_sel_set(t, 0, 0, 8, 0);
    text_is("sel end in trailing blanks", t, "foo bar");
    nt_free(t);
    /* The printed space in the last column of a wrapped row ends the selection. */
    t = nt_new(10, 3);
    feed(t, "xxxxxxfoo bar");
    nt_sel_set(t, 6, 0, 9, 0);
    text_is("sel end on a space at a wrap", t, "foo ");
    nt_free(t);
}

/* Every delimiter ends a word and is a unit of its own; other symbols are word characters. */
static void sel_delims(void)
{
    static const char delims[] = "\"'()[]{}<>|;,`";
    nt_term *t = nt_new(20, 2);
    char line[16], buf[32];
    int i, bad = 0;

    for (i = 0; delims[i]; i++) {
        line[0] = 'a';
        line[1] = 'b';
        line[2] = delims[i];
        memcpy(line + 3, "cd\r\n", 5);
        feed(t, "\033[H\033[2J");
        feed(t, line);
        nt_sel_start(t, 0, 0, NT_SEL_WORD);
        nt_sel_text(t, buf, sizeof(buf));
        bad += strcmp(buf, "ab") != 0;
        nt_sel_start(t, 2, 0, NT_SEL_WORD);
        nt_sel_text(t, buf, sizeof(buf));
        bad += buf[0] != delims[i] || buf[1] != 0;
    }
    feed(t, "\033[H\033[2Ja~b@c:d.e/f-g_h=i+j%k");
    nt_sel_start(t, 0, 0, NT_SEL_WORD);
    nt_sel_text(t, buf, sizeof(buf));
    /* Naive: a short delimiter set (the word runs on), or a long one (":" or "." ends it). */
    CHECK("sel all 14 delimiters", bad == 0 && strcmp(buf, "a~b@c:d.e/f-g_h=i+j%k") == 0);
    nt_free(t);
}

/* WORD and LINE units. */
static void sel_units(void)
{
    nt_term *t = nt_new(20, 4);

    feed(t, "ls /usr/lib;(cd x)\r\n");
    /* Naive: a word is letters and digits only, so a click on "lib" gives "lib". */
    nt_sel_start(t, 9, 0, NT_SEL_WORD);
    text_is("sel word takes a path", t, "/usr/lib");
    CHECK("sel word ends", ends_are(t, 3, 0, 10, 0));
    /* Naive: the delimiter set lacks ';' and '(', so the word is "/usr/lib;(cd". */
    nt_sel_start(t, 13, 0, NT_SEL_WORD);
    text_is("sel word stops at ( and ;", t, "cd");
    sel_delims();
    /* A URL that wraps. Naive: the word stops at the row end ("http://e.com/a/b"). */
    feed(t, "see http://e.com/a/b/c ok");
    nt_sel_start(t, 18, 1, NT_SEL_WORD);
    text_is("sel word across a wrap", t, "http://e.com/a/b/c");
    /* Naive: LINE takes the one row only ("/c ok"). */
    nt_sel_start(t, 2, 2, NT_SEL_LINE);
    text_is("sel line follows the wrap", t, "see http://e.com/a/b/c ok");
    CHECK("sel line ends", ends_are(t, 0, 1, 19, 2));
    nt_sel_start(t, 0, 0, NT_SEL_LINE);
    nt_sel_extend(t, 5, 1);
    text_is("sel line extend", t, "ls /usr/lib;(cd x)\nsee http://e.com/a/b/c ok");
    nt_free(t);
}

/* Extend backwards: the anchor unit stays, the free end grows by whole units. */
static void sel_extend_back(void)
{
    nt_term *t = nt_new(20, 3);
    int had;

    feed(t, "one two\r\nthree four");
    nt_sel_start(t, 7, 1, NT_SEL_WORD);     /* "four" */
    nt_sel_extend(t, 5, 0);                 /* inside "two" */
    /* Naive: the free end becomes the last end, so the ends come out of order
       (7,1 .. 4,0), or the anchor word is cut ("two\nthree f"). */
    CHECK("sel extend back ends", ends_are(t, 4, 0, 9, 1));
    text_is("sel extend back text", t, "two\nthree four");
    /* Forward again: the anchor word stays whole. */
    nt_sel_extend(t, 8, 1);
    CHECK("sel extend forward again", ends_are(t, 6, 1, 9, 1));
    /* After nt_sel_set the whole set range is the anchor. */
    nt_sel_set(t, 0, 1, 4, 1);
    nt_sel_extend(t, 1, 0);
    had = ends_are(t, 1, 0, 4, 1);
    nt_sel_extend(t, 8, 1);
    CHECK("sel extend after set", had && ends_are(t, 0, 1, 8, 1));
    /* Out of range: the ends are clamped into line space. */
    nt_sel_start(t, 50, 9, NT_SEL_CHAR);
    had = ends_are(t, 19, 2, 19, 2);
    CHECK("sel start clamped", had);
    nt_sel_clear(t);
    CHECK("sel clear", had && !nt_sel_get(t, 0, 0, 0, 0) && !nt_sel_has(t, 19, 2));
    nt_free(t);
}

/* The selection moves with pushes into the scrollback, and clears on eviction. */
static void sel_moves(void)
{
    nt_term *t = nt_new(12, 5);
    int i, had, ev;

    nt_set_history(t, 100);
    feed(t, "\033[3;1Hhello\r\nworld\033[5;1H");
    nt_sel_start(t, 0, 2, NT_SEL_WORD);
    /* Output over the selected cells keeps the selection. */
    feed(t, "\033[3;1HHELLO\033[5;1H");
    CHECK("sel stays over output", ends_are(t, 0, 2, 4, 2));
    nt_take_events(t);
    for (i = 0; i < 30; i++)
        feed(t, "\n");
    /* Naive: the selection stays at line 2 and now selects other text. */
    CHECK("sel moves with 30 pushes", ends_are(t, 0, -28, 4, -28));
    CHECK("sel move sets the event", (nt_take_events(t) & NT_EV_SELECTION) != 0);
    text_is("sel text after pushes", t, "HELLO");
    /* Naive: the anchor stays at line 2, so the extension runs from the wrong line. */
    nt_sel_extend(t, 4, -27);
    CHECK("sel anchor moved too", ends_are(t, 0, -28, 4, -27));
    text_is("sel extend after pushes", t, "HELLO\nworld");
    nt_free(t);

    /* Eviction: a ring of 5 lines. */
    t = nt_new(10, 3);
    nt_set_history(t, 5);
    feed(t, "keep\033[3;1H");
    nt_sel_set(t, 0, 0, 3, 0);
    for (i = 0; i < 5; i++)
        feed(t, "\n");
    had = ends_are(t, 0, -5, 3, -5);
    nt_take_events(t);
    feed(t, "\n");
    ev = nt_take_events(t);
    /* Naive: no eviction check, so the selection names a line that is gone (-6 of 5). */
    CHECK("sel clears on eviction", had && !nt_sel_get(t, 0, 0, 0, 0) && (ev & NT_EV_SELECTION));
    nt_free(t);

    /* History off: a pushed selected line is lost at once. */
    t = nt_new(10, 3);
    nt_set_history(t, 0);
    feed(t, "a\033[3;1H");
    nt_sel_set(t, 0, 1, 3, 2);
    feed(t, "\n");
    had = ends_are(t, 0, 0, 3, 1);
    feed(t, "\n");
    /* Naive: the check is against the ring size, not the lines in it. */
    CHECK("sel history off", had && !nt_sel_get(t, 0, 0, 0, 0));
    nt_free(t);
}

/* Region scrolls: a scroll that moves selected rows clears; other rows do not. */
static void sel_region(void)
{
    nt_term *t = nt_new(10, 6);
    int had, ev;

    nt_set_history(t, 100);
    /* Region rows 2..4 (1-based 3..5); the selection on row 5 is outside it. */
    feed(t, "\033[3;5r\033[6;1Hlast\033[5;1H");
    nt_sel_set(t, 0, 5, 3, 5);
    nt_take_events(t);
    feed(t, "\n");
    /* Naive: every scroll moves the selection, so it goes to row 4. */
    CHECK("sel outside the region stays", ends_are(t, 0, 5, 3, 5) &&
                                          !(nt_take_events(t) & NT_EV_SELECTION));
    nt_sel_set(t, 0, 3, 3, 3);
    feed(t, "\n");
    ev = nt_take_events(t);
    /* Naive: no region check, so the selection stays on rows that now hold other text. */
    CHECK("sel region scroll clears", !nt_sel_get(t, 0, 0, 0, 0) && (ev & NT_EV_SELECTION));
    /* Region 1..3 from the top pushes into the scrollback: a selection below it stays. */
    feed(t, "\033[1;3r\033[3;1H");
    nt_sel_set(t, 0, 5, 3, 5);
    feed(t, "\n");
    had = ends_are(t, 0, 5, 3, 5);
    nt_sel_set(t, 0, 1, 3, 1);
    feed(t, "\n");
    CHECK("sel top region push moves", had && ends_are(t, 0, 0, 3, 0));
    /* A selection across the region bottom: rows in the region move, the others do not. */
    nt_sel_set(t, 0, 2, 3, 4);
    had = nt_sel_has(t, 0, 3);
    feed(t, "\n");
    CHECK("sel across region bottom clears", had && !nt_sel_get(t, 0, 0, 0, 0));
    /* A scroll down (RI at the top row) moves the rows too. */
    feed(t, "\033[r\033[1;1H");
    nt_sel_set(t, 0, 2, 3, 2);
    had = nt_sel_has(t, 0, 2);
    feed(t, "\033M");
    CHECK("sel scroll down clears", had && !nt_sel_get(t, 0, 0, 0, 0));
    nt_free(t);
}

/* Clears on resize, alternate screen switch, ED 3 and RIS. */
static void sel_resets(void)
{
    nt_term *t = nt_new(10, 3);
    int had, ev;

    feed(t, "abc");
    nt_sel_set(t, 0, 0, 2, 0);
    had = nt_sel_has(t, 1, 0);
    nt_take_events(t);
    nt_resize(t, 12, 3);
    ev = nt_take_events(t);
    /* Naive: a resize keeps the old line numbers, which now name other text. */
    CHECK("sel clears on resize", had && !nt_sel_get(t, 0, 0, 0, 0) && (ev & NT_EV_SELECTION));

    nt_sel_set(t, 0, 0, 2, 0);
    had = nt_sel_has(t, 1, 0);
    feed(t, "\033[?1049h");
    ev = nt_take_events(t);
    CHECK("sel clears on alt switch", had && !nt_sel_get(t, 0, 0, 0, 0) && (ev & NT_EV_SELECTION));
    nt_sel_set(t, 0, 0, 2, 0);
    had = nt_sel_has(t, 1, 0);
    feed(t, "\033[?1049l");
    CHECK("sel clears on alt leave", had && !nt_sel_get(t, 0, 0, 0, 0));

    nt_sel_set(t, 0, 0, 2, 0);
    had = nt_sel_has(t, 1, 0);
    feed(t, "\033[3J");
    CHECK("sel clears on ED 3", had && !nt_sel_get(t, 0, 0, 0, 0));
    nt_sel_set(t, 0, 0, 2, 0);
    had = nt_sel_has(t, 1, 0);
    feed(t, "\033c");
    CHECK("sel clears on RIS", had && !nt_sel_get(t, 0, 0, 0, 0));
    /* No selection: a reset sets no event. Naive: the event on every reset. */
    nt_sel_set(t, 0, 0, 2, 0);
    had = nt_sel_has(t, 1, 0);
    nt_sel_clear(t);
    nt_take_events(t);
    nt_resize(t, 10, 3);
    CHECK("sel no event without a selection", had && !(nt_take_events(t) & NT_EV_SELECTION));
    nt_free(t);
}

/* History rows: only the first ncells cells are valid (stale cells follow them). */
static void sel_short_history(void)
{
    nt_term *t = nt_new(100, 2);
    char line[101];
    int i, n = 0;

    nt_set_history(t, 3);
    for (i = 0; i < 100; i++)
        line[i] = 'X';
    line[100] = 0;
    for (i = 0; i < 5; i++) {
        feed(t, line);
        feed(t, "\r\n");
    }
    nt_resize(t, 80, 2);
    feed(t, "a\r\na\r\na\r\na\r\n");
    nt_resize(t, 100, 2);
    nt_line(t, -1, &n);
    nt_sel_start(t, 0, -1, NT_SEL_LINE);
    /* Naive: the text reads every cell to nt_cols, so stale X cells follow "a". */
    text_is("sel short history text", t, n == 80 ? "a" : "(the setup gives no 80-cell row)");
    nt_free(t);
}

/* A wrapped line in the scrollback joins as on the screen (the M2.1 wrap flag). */
static void sel_history_wrap(void)
{
    nt_term *t = nt_new(10, 3);

    nt_set_history(t, 100);
    feed(t, "abcdefghijneedle\r\n\r\n\r\n\r\n");
    /* Naive: the scrollback has no wrap flag, so a "\n" splits the line ("abcdefghij\nneedle"). */
    nt_sel_set(t, 0, -3, 5, -2);
    text_is("sel history wrap joins", t, "abcdefghijneedle");
    /* Naive: LINE in the scrollback takes one row only ("needle"). */
    nt_sel_start(t, 2, -2, NT_SEL_LINE);
    text_is("sel history wrap line", t, "abcdefghijneedle");
    CHECK("sel history wrap line ends", nt_history_count(t) == 3 && ends_are(t, 0, -3, 9, -2));
    nt_free(t);
}

/* 85 letters of the a..z cycle at 80 columns: a wrapped row and 5 letters after it. */
static void feed_85(nt_term *t, char *line)
{
    int i;

    for (i = 0; i < 85; i++)
        line[i] = (char)('a' + i % 26);
    line[85] = 0;
    feed(t, line);
}

/* A wider window leaves blank cells (ch 0) at the end of a wrapped row (M5.2). They are
   not text: copy, WORD and Find join the two rows as if the window had not changed. */
static void sel_resize_join(void)
{
    nt_term *t = nt_new(80, 3);
    char line[90], want[90];

    nt_set_history(t, 100);
    feed_85(t, line);
    nt_resize(t, 81, 3);
    /* Naive: the new cell 80 of the wrapped row reads as a blank, so the join has a space. */
    nt_sel_set(t, 0, 0, 4, 1);
    text_is("sel resize 80 to 81 joins", t, line);
    /* Naive: WORD stops at the new blank cell (80 letters only). */
    nt_sel_start(t, 3, 0, NT_SEL_WORD);
    text_is("sel resize word joins", t, line);
    CHECK("sel resize word ends", ends_are(t, 0, 0, 4, 1));
    nt_sel_start(t, 2, 1, NT_SEL_WORD);
    text_is("sel resize word joins back", t, line);
    /* The same after both rows moved into the scrollback (it keeps the 81 cells). */
    feed(t, "\r\n\r\n\r\n");
    nt_sel_set(t, 0, -2, 4, -1);
    text_is("sel resize join in the scrollback", t, nt_history_count(t) == 2 ? line : "(no history)");
    nt_free(t);

    /* A run of 5 blank cells (80 to 85 columns). Naive: a step passes over one cell only. */
    t = nt_new(80, 3);
    feed_85(t, line);
    nt_resize(t, 85, 3);
    nt_sel_set(t, 0, 0, 4, 1);
    text_is("sel resize 80 to 85 joins", t, line);
    nt_sel_start(t, 3, 0, NT_SEL_WORD);
    CHECK("sel resize 80 to 85 word ends", ends_are(t, 0, 0, 4, 1));
    nt_sel_start(t, 2, 1, NT_SEL_WORD);
    CHECK("sel resize 80 to 85 word ends back", ends_are(t, 0, 0, 4, 1));
    nt_free(t);

    /* A printed space in column 79 stays text after the resize. Naive: the space and the
       new blank cell both give a space ("x.. yyyyy" with two spaces), or none of them. */
    t = nt_new(80, 3);
    memset(want, 'x', 79);
    memcpy(want + 79, " yyyyy", 7);
    feed(t, want);
    nt_resize(t, 81, 3);
    nt_sel_set(t, 0, 0, 4, 1);
    text_is("sel resize printed space stays", t, want);
    nt_free(t);
}

void unit_select(void)
{
    sel_wide();
    sel_wrap();
    sel_blanks();
    sel_units();
    sel_extend_back();
    sel_moves();
    sel_region();
    sel_resets();
    sel_short_history();
    sel_history_wrap();
    sel_resize_join();
}

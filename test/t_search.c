/*
 * t_search.c: unit checks for the search (M2.2).
 *
 * The comment of each check names the naive implementation that it catches.
 */
#include <string.h>
#include "tests.h"

/* Search for s; 1 when it hits at exactly (x0, l0) .. (x1, l1). */
static int hit_at(nt_term *t, const char *s, int flags, int fx, int fl,
                  int x0, int l0, int x1, int l1)
{
    int a = -99, b = -99, c = -99, d = -99;

    return nt_search(t, s, (int)strlen(s), flags, fx, fl, &a, &b, &c, &d) == 1 &&
           a == x0 && b == l0 && c == x1 && d == l1;
}

static int no_hit(nt_term *t, const char *s, int flags)
{
    int a, b, c, d;

    return nt_search(t, s, (int)strlen(s), flags, 0, 0, &a, &b, &c, &d) == 0;
}

/* Forward, back, wrap-around, and a start out of range. */
static void find_order(void)
{
    nt_term *t = nt_new(20, 5);

    feed(t, "foo1 xx\r\nbar\r\nfoo2\r\nFoo3");
    /* Naive: the search starts at (from) and not after it, so it finds row 0 again. */
    CHECK("find forward", hit_at(t, "foo", 0, 0, 0, 0, 2, 2, 2));
    CHECK("find back", hit_at(t, "foo", NT_FIND_BACK, 0, 2, 0, 0, 2, 0));
    /* Naive: no wrap-around, so the search after the last hit fails. */
    CHECK("find wraps forward", hit_at(t, "foo", 0, 0, 3, 0, 0, 2, 0));
    CHECK("find wraps back", hit_at(t, "foo", NT_FIND_BACK, 0, 0, 0, 3, 2, 3));
    /* One hit, the search starts on it: it wraps once and finds it again. */
    CHECK("find the only hit again", hit_at(t, "bar", 0, 0, 1, 0, 1, 2, 1) &&
                                     hit_at(t, "bar", NT_FIND_BACK, 0, 1, 0, 1, 2, 1));
    /* Find starts at the bottom of the screen: out of range is allowed. */
    CHECK("find back from below", hit_at(t, "foo", NT_FIND_BACK, 0, 5, 0, 3, 2, 3));
    CHECK("find forward from above", hit_at(t, "foo", 0, -1, -1000, 0, 0, 2, 0));
    /* No hit: 0. The positive search in the same check proves the search runs. */
    CHECK("find no hit", hit_at(t, "xx", 0, 0, 0, 5, 0, 6, 0) && no_hit(t, "zzz", 0) &&
                         no_hit(t, "", 0));
    nt_free(t);
}

/* Case folding: ASCII and Latin-1 without NT_FIND_CASE; exact with it. */
static void find_case(void)
{
    nt_term *t = nt_new(20, 3);

    feed(t, "Foo caf\xc3\xa9 \xc3\x97\r\nfOO");
    /* Naive: the flag is ignored, so "FOO" finds "fOO" with case on (or misses "Foo" with it off). */
    CHECK("find case off", hit_at(t, "FOO", 0, 0, 0, 0, 1, 2, 1) &&
                           hit_at(t, "FOO", 0, 0, 1, 0, 0, 2, 0));
    CHECK("find case on", hit_at(t, "Foo", NT_FIND_CASE, 0, 1, 0, 0, 2, 0) &&
                          no_hit(t, "FOO", NT_FIND_CASE));
    /* Naive: ASCII folding only, so "CAF\xc3\x89" misses "caf\xc3\xa9". */
    CHECK("find Latin-1 fold", hit_at(t, "CAF\xc3\x89", 0, 0, 0, 4, 0, 7, 0) &&
                               no_hit(t, "CAF\xc3\x89", NT_FIND_CASE));
    /* Naive: a fold of the whole range 0xC0..0xDE, so U+00D7 matches U+00F7. */
    CHECK("find times is not divide", hit_at(t, "\xc3\x97", 0, 0, 0, 9, 0, 9, 0) &&
                                      no_hit(t, "\xc3\xb7", 0));
    nt_free(t);
}

/* Wrapped lines join: a hit can cross a wrap, and not a plain line end. */
static void find_wrap(void)
{
    nt_term *t = nt_new(10, 4);

    feed(t, "aaaaaaaneedle\r\nnee\r\ndle");
    /* Naive: each row on its own, so "needle" across the wrap is missed. */
    CHECK("find across a wrap", hit_at(t, "needle", 0, -1, 0, 7, 0, 2, 1));
    /* Naive: every row end joins, so "nee" + "dle" on two lines is a hit. */
    CHECK("find not across a line end", hit_at(t, "nee", 0, 2, 1, 0, 2, 2, 2) &&
                                        hit_at(t, "needle", 0, 2, 1, 7, 0, 2, 1));
    nt_free(t);

    t = nt_new(10, 3);
    /* A wide character: one code point, and the hit ends on its right half. */
    feed(t, "x\xe4\xb8\x80y\r\n");
    CHECK("find wide", hit_at(t, "\xe4\xb8\x80y", 0, -1, 0, 1, 0, 3, 0) &&
                       hit_at(t, "x\xe4\xb8\x80", 0, -1, 0, 0, 0, 2, 0));
    /* A wide character that did not fit in the last column: the cell it left is not text. */
    feed(t, "aaaaaaaaa\xe4\xb8\x80");
    /* Naive: the left-over cell is a space, so "a" + U+4E00 is missed. */
    CHECK("find wide wrap edge", hit_at(t, "a\xe4\xb8\x80", 0, -1, 1, 8, 1, 1, 2));
    nt_free(t);
}

/* The search covers the scrollback. */
static void find_history(void)
{
    nt_term *t = nt_new(10, 3);
    int i;

    nt_set_history(t, 100);
    feed(t, "marker\r\n");
    for (i = 0; i < 5; i++)
        feed(t, "\r\n");
    /* Naive: the search covers the screen only. */
    CHECK("find in the scrollback only", nt_history_count(t) == 4 &&
                                         hit_at(t, "marker", 0, 0, 0, 0, -4, 5, -4) &&
                                         hit_at(t, "marker", NT_FIND_BACK, 0, 0, 0, -4, 5, -4));
    nt_free(t);
}

/* History rows: only the first ncells cells are valid (stale cells follow them). */
static void find_short_history(void)
{
    nt_term *t = nt_new(100, 2);
    char line[101];
    int i;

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
    /* Naive: the search reads every cell to nt_cols, so it finds the stale X cells. */
    CHECK("find short history row", nt_history_count(t) == 3 &&
                                    hit_at(t, "a", 0, 0, 0, 0, -3, 0, -3) && no_hit(t, "X", 0));
    nt_free(t);
}

/* A hit past nt_cols on a wider scrollback line becomes the selection (Find Next). */
static void find_wide_history(void)
{
    nt_term *t = nt_new(100, 2);
    char buf[16];
    int a = -1, b = -1, c = -1, d = -1, got;

    nt_set_history(t, 10);
    feed(t, "\033[1;83Hzz\033[1;91Hzz\r\n\r\n");
    nt_resize(t, 80, 2);
    got = hit_at(t, "zz", 0, 0, 0, 82, -1, 83, -1);
    nt_sel_set(t, 82, -1, 83, -1);
    nt_sel_get(t, &a, &b, &c, &d);
    nt_sel_text(t, buf, sizeof(buf));
    /* Naive: nt_sel_set clamps x to nt_cols, so the hit becomes cell 79 and the
       next search from the selection finds the same hit again. */
    CHECK("find hit on a wide history line", got && a == 82 && b == -1 && c == 83 && d == -1 &&
                                             strcmp(buf, "zz") == 0 &&
                                             hit_at(t, "zz", 0, c, d, 90, -1, 91, -1));
    nt_free(t);
}

/* A hit across a wrap in the scrollback (the M2.1 wrap flag). */
static void find_history_wrap(void)
{
    nt_term *t = nt_new(10, 3);

    nt_set_history(t, 100);
    feed(t, "abcdefghijneedle\r\n\r\n\r\n\r\n");
    /* Naive: the scrollback has no wrap flag, so "jnee" across the wrap is missed. */
    CHECK("find across a wrap in the scrollback", nt_history_count(t) == 3 &&
          hit_at(t, "jnee", 0, 0, 0, 9, -3, 2, -2) &&
          hit_at(t, "jnee", NT_FIND_BACK, 0, 0, 9, -3, 2, -2));
    nt_free(t);
}

/* The alternate screen has no scrollback: its search covers the screen rows only. */
static void find_alt_screen(void)
{
    nt_term *t = nt_new(10, 3);
    int i;

    nt_set_history(t, 100);
    feed(t, "needle\r\n");
    for (i = 0; i < 5; i++)
        feed(t, "\r\n");
    feed(t, "\033[?1049h\033[H\033[2J\033[2;3Hneedle");
    /* Naive: the search also covers the main screen's history, which the view cannot show
       on the alternate screen. Forward from the bottom wraps to the oldest line and hits it. */
    CHECK("find on the alternate screen skips the history",
          nt_mode(t, NT_MODE_ALT_SCREEN) && nt_history_count(t) == 4 &&
          hit_at(t, "needle", 0, 10, 2, 2, 1, 7, 1) &&
          hit_at(t, "needle", NT_FIND_BACK, 10, 2, 2, 1, 7, 1) &&
          hit_at(t, "needle", 0, 0, -4, 2, 1, 7, 1));
    nt_free(t);
}

/* A wider window leaves blank cells at the end of a wrapped row (M5.2): Find joins the rows. */
static void find_resize_join(void)
{
    nt_term *t = nt_new(80, 3);
    char line[86];
    int i;

    nt_set_history(t, 100);
    for (i = 0; i < 85; i++)
        line[i] = (char)('a' + i % 26);
    line[85] = 0;
    feed(t, line);
    nt_resize(t, 81, 3);
    /* Cells 75..79 and 0..4 of the next row. The a..z cycle has the same 10 letters at
       cell 23 too, so the search starts after cell 60. Naive: the new blank cell 80 reads
       as a space, the join misses, and the search wraps around to cell 23. */
    CHECK("find resize 80 to 81 across the join", hit_at(t, "xyzabcdefg", 0, 60, 0, 75, 0, 4, 1));
    CHECK("find resize 80 to 81 across the join back",
          hit_at(t, "xyzabcdefg", NT_FIND_BACK, 10, 1, 75, 0, 4, 1));
    feed(t, "\r\n\r\n\r\n");
    CHECK("find resize join in the scrollback", nt_history_count(t) == 2 &&
          hit_at(t, "xyzabcdefg", 0, 60, -2, 75, -2, 4, -1));
    nt_free(t);

    /* A run of 5 blank cells (80 to 85). Naive: a skip of one cell only. */
    t = nt_new(80, 3);
    feed(t, line);
    nt_resize(t, 85, 3);
    CHECK("find resize 80 to 85 across the join", hit_at(t, "xyzabcdefg", 0, 60, 0, 75, 0, 4, 1));
    nt_free(t);
}

void unit_search(void)
{
    find_order();
    find_case();
    find_wrap();
    find_history();
    find_short_history();
    find_wide_history();
    find_history_wrap();
    find_alt_screen();
    find_resize_join();
}

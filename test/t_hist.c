/*
 * t_hist.c: unit checks for the scrollback ring, its wrap flags, nt_history_pushed
 * and nt_dump_view, and where a combining mark joins (M2.1).
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "tests.h"

/* The ASCII text of line L (its first ncells cells, trailing blanks cut); "-" when out of range. */
static const char *text_of(nt_term *t, int line)
{
    static char buf[256];
    const nt_cell *r;
    int n, i;

    r = nt_line(t, line, &n);
    if (!r)
        return "-";
    for (i = 0; i < n && i < (int)sizeof(buf) - 1; i++)
        buf[i] = (char)(r[i].ch >= 0x20 && r[i].ch < 0x7F ? r[i].ch : ' ');
    while (i > 0 && buf[i - 1] == ' ')
        i--;
    buf[i] = 0;
    return buf;
}

/* Line L must hold the text want. */
static void line_is(const char *name, nt_term *t, int line, const char *want)
{
    const char *got = text_of(t, line);

    if (strcmp(got, want) == 0)
        npass++;
    else
        fail(name, "line text", got, want);
}

/* Feed the lines "<i>\r\n" for i = from..to-1. */
static void feed_numbers(nt_term *t, int from, int to)
{
    char buf[32];
    int i;

    for (i = from; i < to; i++) {
        sprintf(buf, "%d\r\n", i);
        feed(t, buf);
    }
}

/* nt_dump_view(t, top) must equal want. */
static void hview_is(const char *name, nt_term *t, int top, const char *want)
{
    char buf[1024];

    nt_dump_view(t, top, buf, sizeof(buf));
    if (strcmp(buf, want) == 0)
        npass++;
    else
        fail(name, "nt_dump_view text", buf, want);
}

/* The wrap flag goes into the ring with its line and comes back out with it. */
static void wrap_push_pop(void)
{
    nt_term *t = nt_new(10, 3);

    /* "0123456789" wraps onto "AB"; both scroll off */
    feed(t, "0123456789AB\r\nC\r\nD\r\nE");
    CHECK("hist wrap count", nt_history_count(t) == 2);
    line_is("hist wrap line -2", t, -2, "0123456789");
    CHECK("hist wrap survives push", nt_line_wrapped(t, -2) == 1);
    CHECK("hist wrap unset stays unset", nt_line_wrapped(t, -1) == 0);
    CHECK("hist wrap out of range", nt_line_wrapped(t, -3) == 0);
    /* grow: both lines come back to the screen with their flags */
    nt_resize(t, 10, 5);
    CHECK("hist wrap pulled back", nt_history_count(t) == 0);
    line_is("hist wrap row 0", t, 0, "0123456789");
    CHECK("hist wrap survives pop", nt_row_wrapped(t, 0) == 1);
    CHECK("hist wrap pop unset", nt_row_wrapped(t, 1) == 0);
    /* shrink: the rows above the cursor go into the ring with their flags */
    nt_resize(t, 10, 2);
    CHECK("hist wrap shrink count", nt_history_count(t) == 3);
    line_is("hist wrap shrink line -3", t, -3, "0123456789");
    CHECK("hist wrap survives shrink push", nt_line_wrapped(t, -3) == 1 && nt_line_wrapped(t, -2) == 0);
    nt_free(t);
}

/* A full ring drops its oldest line; nt_history_pushed counts every push. */
static void eviction(void)
{
    nt_term *t = nt_new(4, 2);
    unsigned long before;

    CHECK("limit default 10000", nt_history_limit(t) == 10000);
    nt_set_history(t, 3);
    CHECK("limit set 3", nt_history_limit(t) == 3);
    before = nt_history_pushed(t);
    feed(t, "1\r\n2\r\n3\r\n4\r\n5\r\n6");
    CHECK("evict 3 count", nt_history_count(t) == 3);
    line_is("evict 3 oldest", t, -3, "2");
    line_is("evict 3 newest", t, -1, "4");
    CHECK("evict 3 beyond", nt_line(t, -4, 0) == 0);
    CHECK("evict 3 pushed", (long)(nt_history_pushed(t) - before) == 4);
    nt_free(t);

    t = nt_new(8, 1);
    nt_set_history(t, 1000);
    before = nt_history_pushed(t);
    feed_numbers(t, 0, 2500);
    CHECK("evict 1000 count", nt_history_count(t) == 1000);
    line_is("evict 1000 oldest", t, -1000, "1500");
    line_is("evict 1000 newest", t, -1, "2499");
    CHECK("evict 1000 beyond", nt_line(t, -1001, 0) == 0);
    CHECK("evict 1000 pushed 2500", (long)(nt_history_pushed(t) - before) == 2500);
    nt_free(t);
}

/* The default ring (10,000 lines) grows past each 1,000-line step and keeps every line and flag. */
static void growth(void)
{
    nt_term *t = nt_new(8, 1);
    unsigned long before = nt_history_pushed(t);

    feed_numbers(t, 0, 999);
    /* push 999: "ABCDEFGH" wraps onto "I"; push 1000 ("I") is the first past the step */
    feed(t, "ABCDEFGHI\r\n");
    feed_numbers(t, 1001, 1500);
    CHECK("grow count 1500", nt_history_count(t) == 1500);
    line_is("grow oldest", t, -1500, "0");
    line_is("grow line 998", t, -502, "998");
    line_is("grow wrapped line", t, -501, "ABCDEFGH");
    CHECK("grow keeps wrap", nt_line_wrapped(t, -501) == 1 && nt_line_wrapped(t, -500) == 0);
    line_is("grow first past step", t, -500, "I");
    line_is("grow newest", t, -1, "1499");
    feed_numbers(t, 1500, 10500);
    CHECK("grow cap 10000", nt_history_count(t) == 10000);
    line_is("grow cap oldest", t, -10000, "500");
    line_is("grow cap newest", t, -1, "10499");
    CHECK("grow pushed 10500", (long)(nt_history_pushed(t) - before) == 10500);
    /* a smaller length keeps the newest lines; a larger one lets the ring grow again */
    nt_set_history(t, 2500);
    CHECK("set history keeps newest", nt_history_count(t) == 2500);
    line_is("set history oldest", t, -2500, "8000");
    feed_numbers(t, 10500, 10501);
    line_is("set history evicts at the new length", t, -2500, "8001");
    CHECK("limit set 2500", nt_history_limit(t) == 2500);
    nt_set_history(t, 5000);
    feed_numbers(t, 10501, 11501);
    CHECK("set history grows again", nt_history_count(t) == 3500);
    line_is("set history grown oldest", t, -3500, "8001");
    nt_free(t);
}

/* A wider resize reallocates a full ring: lines, cell counts and wrap flags stay. */
static void width_grow_full(void)
{
    nt_term *t = nt_new(6, 1);
    unsigned long before;
    int n = -1;

    nt_set_history(t, 3);
    before = nt_history_pushed(t);
    feed(t, "0\r\n1\r\nabcdefg\r\nZ");
    CHECK("wgrow full", nt_history_count(t) == 3);
    nt_resize(t, 10, 1);
    CHECK("wgrow count", nt_history_count(t) == 3);
    line_is("wgrow oldest", t, -3, "1");
    line_is("wgrow wrapped", t, -2, "abcdef");
    nt_line(t, -2, &n);
    CHECK("wgrow keeps cell count", n == 6);
    CHECK("wgrow keeps wrap", nt_line_wrapped(t, -2) == 1 && nt_line_wrapped(t, -1) == 0);
    feed(t, "\r\nY");
    line_is("wgrow evicts oldest", t, -3, "abcdef");
    CHECK("wgrow wrap after evict", nt_line_wrapped(t, -3) == 1);
    nt_line(t, -1, &n);
    CHECK("wgrow new line width", n == 10);
    CHECK("wgrow pushed", (long)(nt_history_pushed(t) - before) == 5);
    nt_free(t);
}

/* The view shows the oldest of more than 1,000 lines after the screen changes. */
static void view_after_mutations(void)
{
    nt_term *t = nt_new(10, 2);

    feed_numbers(t, 0, 1200);
    feed(t, "\033[2J\033[Hnew");
    CHECK("hview count", nt_history_count(t) == 1199);
    hview_is("hview oldest", t, -1199,
             "view top=-1199 history=1199\n"
             "row 0 |0         |\n"
             "row 1 |1         |\n");
    hview_is("hview seam", t, -1,
             "view top=-1 history=1199\n"
             "row 0 |1198      |\n"
             "row 1 |new       |\n");
    /* narrower, then more output: the view counts from the newest line */
    nt_resize(t, 6, 2);
    feed(t, "\r\nnext\r\n");
    hview_is("hview after resize", t, -2,
             "view top=-2 history=1200\n"
             "row 0 |1198  |\n"
             "row 1 |new   |\n");
    nt_free(t);
}

/*
 * Stale slot: a line pushed at 10 columns into a slot that held a 12-column line
 * leaves cells 10 and 11 of the slot stale. After a widen back to 12 (no new
 * allocation: the slots are already 12 wide), the view must show blanks there.
 */
static void stale_slot(void)
{
    nt_term *t = nt_new(12, 1);
    int n = -1;

    nt_set_history(t, 3);
    feed(t, "ABCDEFGHIJKL\r\nABCDEFGHIJKL\r\nABCDEFGHIJKL\r\nABCDEFGHIJKL\r\n");
    nt_resize(t, 10, 1);
    feed(t, "abcdefghij\r\nabcdefghij\r\nabcdefghij\r\n");
    nt_resize(t, 12, 1);
    nt_line(t, -1, &n);
    CHECK("stale slot cell count", n == 10);
    hview_is("stale slot view", t, -1,
             "view top=-1 history=3\n"
             "row 0 |abcdefghij  |\n");
    nt_free(t);
}

/*
 * A wide character that a narrower screen cuts at the last column: the pop must
 * blank it, also when the line fills every column of the row (6 cells into 5).
 */
static void pop_wide_last(void)
{
    nt_term *t = nt_new(6, 1);
    char *d;

    feed(t, "abcd\xe3\x81\x8b\r\n");
    nt_resize(t, 5, 2);
    CHECK("pop wide last pulled back", nt_history_count(t) == 0);
    CHECK("pop wide last no wide cell", nt_row(t, 0)[4].width != 2);
    d = dump_of(t);
    if (strstr(d, "row 0 |abcd |\n"))
        npass++;
    else
        fail("pop wide last dump", "row 0 |abcd |", d, 0);
    free(d);
    nt_free(t);
}

/* The code point of cell (x, y). */
static unsigned int ch_at(nt_term *t, int x, int y)
{
    return nt_row(t, y)[x].ch;
}

/*
 * A mark joins only the last printed cell while the cursor stays where that print
 * left it. A cursor move, an erase, a scroll, a screen switch or a resize drops it.
 */
static void compose_last(void)
{
    nt_term *t = nt_new(5, 2);

    feed(t, "ab\b\xcc\x81");
    CHECK("mark after BS dropped", ch_at(t, 0, 0) == 'a' && ch_at(t, 1, 0) == 'b');
    nt_free(t);

    t = nt_new(5, 2);
    feed(t, "e\r\xcc\x81");
    CHECK("mark after CR dropped", ch_at(t, 0, 0) == 'e');
    nt_free(t);

    t = nt_new(5, 2);
    feed(t, "\033[2;1Ho\033[1;1He\033[S\xcc\x81");
    CHECK("mark after scroll dropped", ch_at(t, 0, 0) == 'o');
    nt_free(t);

    t = nt_new(5, 2);
    feed(t, "e\033[?47h\033[?47l\xcc\x81");
    CHECK("mark after screen switch dropped", ch_at(t, 0, 0) == 'e');
    nt_free(t);

    t = nt_new(5, 2);
    feed(t, "e\033[X\xcc\x81");
    CHECK("mark after erase dropped", ch_at(t, 0, 0) == 'e');
    nt_free(t);

    t = nt_new(5, 2);
    feed(t, "e");
    nt_resize(t, 6, 2);
    feed(t, "\xcc\x81");
    CHECK("mark after resize dropped", ch_at(t, 0, 0) == 'e');
    nt_free(t);

    t = nt_new(5, 2);
    feed(t, "e\033[1;1H\033[Ce\xcc\x81");
    CHECK("mark after a new print joins", ch_at(t, 0, 0) == 'e' && ch_at(t, 1, 0) == 0xE9);
    nt_free(t);
}

void unit_hist(void)
{
    wrap_push_pop();
    eviction();
    growth();
    width_grow_full();
    view_after_mutations();
    stale_slot();
    pop_wide_last();
    compose_last();
}

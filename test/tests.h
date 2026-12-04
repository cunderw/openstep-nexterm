/*
 * tests.h: the check API that run_tests.c shares with the unit files test/t_*.c.
 * Each M2 core unit writes its checks in its own file:
 *   t_hist.c unit_hist (M2.1), t_select.c unit_select and t_search.c unit_search (M2.2),
 *   t_mouse.c unit_mouse (M2.3), t_theme.c unit_theme (M4.1).
 * C89, for the Mac and the guest cc.
 */
#ifndef NT_TESTS_H
#define NT_TESTS_H

#include "nt.h"

extern int npass, nfail;

/* Count one failure and print it (a and b are optional "got" and "want" texts). */
void fail(const char *name, const char *why, const char *a, const char *b);
#define CHECK(name, cond) do { if (cond) npass++; else fail(name, #cond, 0, 0); } while (0)

/* Feed a C string to the core. */
void feed(nt_term *t, const char *s);
/* nt_dump into a new buffer (free it). */
char *dump_of(nt_term *t);

void unit_hist(void);
void unit_select(void);
void unit_search(void);
void unit_mouse(void);
void unit_theme(void);

#endif

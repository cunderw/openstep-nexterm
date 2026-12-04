/*
 * ntrec - headless pty recorder for NeXTerm test fixtures (C89, OPENSTEP 4.2).
 *
 * ntrec starts PROGRAM on a pty at a given size. It sends input from a
 * script file and writes every output byte to OUT. It writes events to
 * OUT.log and output chunk times to OUT.timing ("MS BYTES" per line).
 *
 * Usage (as root or as the user):
 *   ntrec [-s COLSxROWS] [-u USER] [-d DIR] [-t TERM] [-e NAME=VALUE]...
 *         [-a] [-w SECS] [-m SECS] -i SCRIPT -o OUT PROGRAM [ARGS...]
 *     -s  pty size (default 80x24)
 *     -u  run as USER (ntrec opens its files as the caller, then drops to USER)
 *     -d  working directory (default: the user's home)
 *     -t  TERM value (default xterm-256color)
 *     -e  extra environment entry (repeat for more)
 *     -a  answer terminal queries (DA1, DA2, DSR 5n, DECRQM, XTVERSION,
 *         OSC 10/11/12, window size 14t/18t, XTGETTCAP, DECRQSS).
 *         CPR (CSI 6n) gets no answer: ntrec does not track the cursor.
 *     -w  seconds to wait for the child after the script ends (default 10)
 *     -m  hard limit for the whole run in seconds (default 600). Every wait
 *         and every blocked write stops at the limit; ntrec then logs
 *         "limit", stops the child (up to 5 s more) and exits with status 2.
 *
 * Script verbs, one per line ('#' starts a comment line):
 *   sleep MS              wait MS milliseconds (output is still read)
 *   send TEXT             write TEXT; escapes \e \r \n \t \b \s \\ \xHH
 *                         (status 2 if the child has exited)
 *   send-alive TEXT       as send, but skip it if the child has exited
 *   expect TEXT SECS      wait until TEXT is in the output after the last
 *                         match; on timeout ntrec stops with status 2
 *   idle MS SECS          wait until no output came for MS milliseconds;
 *                         on timeout ntrec stops with status 2
 *   resize COLS ROWS      TIOCSWINSZ on the master (SIGWINCH to the child)
 *   exit SECS             wait until the child exits; status 2 on timeout
 *
 * Exit status: 0 all verbs passed, 1 usage or setup error, 2 a wait failed.
 * The log names each query and answer, never output text.
 *
 * Build in the guest: cc -O -o ntrec ntrec.c ../app/ntpty.c -I../app
 */
#include <libc.h>
#include <sys/types.h>
#include <sys/time.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <fcntl.h>
#include <signal.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <pwd.h>
#include "ntpty.h"

#define MAXLINES 512
#define MAXENV 64

static int rows = 24, cols = 80, answer = 0, master = -1, childPid = -1, childDone = 0;
static FILE *logf, *timf;
static int outfd = -1;
static struct timeval t0;

/* All output stays in memory for 'expect'. */
static char *obuf;
static long olen, ocap, omark;
static long lastOutMs;

/* The -m deadline in ms since t0. limitHit is set when a wait or write stops at it. */
static long deadlineMs;
static int limitHit;

static long nowMs(void)
{
    struct timeval t;
    gettimeofday(&t, NULL);
    return (t.tv_sec - t0.tv_sec) * 1000L + (t.tv_usec - t0.tv_usec) / 1000L;
}

static void logEv(const char *fmt, const char *a, long n)
{
    fprintf(logf, "%7ld ", nowMs());
    fprintf(logf, fmt, a, n);
    fputc('\n', logf);
    fflush(logf);
}

/* Return end, or the -m deadline if that comes first. */
static long clampEnd(long end)
{
    if (end > deadlineMs) end = deadlineMs;
    return end;
}

/* True once the -m deadline has passed. */
static int overLimit(void)
{
    if (nowMs() >= deadlineMs) limitHit = 1;
    return limitHit;
}

static void sendBytes(const char *s, int n, const char *why)
{
    int off = 0, k;
    while (off < n) {
        k = write(master, s + off, n - off);
        if (k < 0) {
            if ((errno == EWOULDBLOCK || errno == EINTR) && !overLimit()) { usleep(10000); continue; }
            logEv("write error (%s) %ld", why, (long)errno);
            return;
        }
        off += k;
    }
    logEv("send %s %ld bytes", why, (long)n);
}

/* ---- Query detector (only for -a). A small VT parser state machine. ---- */

enum { S_GROUND, S_ESC, S_CSI, S_OSC, S_OSCESC, S_DCS, S_DCSESC, S_STR, S_STRESC };
static int qs = S_GROUND;
static char qbuf[256];
static int qlen;

static void qadd(int c)
{
    if (qlen < (int)sizeof(qbuf) - 1) qbuf[qlen++] = (char)c;
    qbuf[qlen] = 0;
}

static void reply(const char *what, const char *r)
{
    char name[300];
    sprintf(name, "answer %.60s ->", what);
    logEv("%s %ld bytes", name, (long)strlen(r));
    if (answer) sendBytes(r, strlen(r), "reply");
}

static void noAnswer(const char *what)
{
    logEv("query %s (no answer)", what, 0L);
}

static void csiDone(int fin)
{
    /* qbuf holds the parameter and intermediate bytes, fin the final byte. */
    char r[200], what[300];
    int p = atoi(qbuf[0] == '?' || qbuf[0] == '>' ? qbuf + 1 : qbuf);

    sprintf(what, "CSI %.40s%c", qbuf, fin);
    if (fin == 'c' && (qbuf[0] == 0 || strcmp(qbuf, "0") == 0)) {
        reply(what, "\033[?62;22c");
    } else if (fin == 'c' && qbuf[0] == '>') {
        reply(what, "\033[>0;95;0c");
    } else if (fin == 'n' && strcmp(qbuf, "5") == 0) {
        reply(what, "\033[0n");
    } else if (fin == 'n' && (strcmp(qbuf, "6") == 0 || strcmp(qbuf, "?6") == 0)) {
        noAnswer(what);
    } else if (fin == 'p' && qlen > 0 && qbuf[qlen - 1] == '$') {
        /* DECRQM: report "reset" (2) for the M1 list, "not recognized" (0) else. */
        static const int known[] = { 1, 6, 7, 25, 47, 1000, 1002, 1006, 1047, 1048, 1049, 2004, 2026, 0 };
        int i, v = 0;
        if (qbuf[0] == '?') for (i = 0; known[i]; i++) if (known[i] == p) v = 2;
        sprintf(r, "\033[%s%d;%d$y", qbuf[0] == '?' ? "?" : "", p, v);
        reply(what, r);
    } else if (fin == 'q' && qbuf[0] == '>') {
        reply(what, "\033P>|NeXTerm(0.0)\033\\");
    } else if (fin == 't' && p == 18) {
        sprintf(r, "\033[8;%d;%dt", rows, cols);
        reply(what, r);
    } else if (fin == 't' && p == 14) {
        sprintf(r, "\033[4;%d;%dt", rows * 16, cols * 8);
        reply(what, r);
    } else if (fin == 't' && (p == 16)) {
        reply(what, "\033[6;16;8t");
    } else if (fin == 'u' && qbuf[0] == '?') {
        noAnswer(what);
    }
}

static void oscDone(void)
{
    char r[200], what[300];
    int n = atoi(qbuf);
    char *semi = strchr(qbuf, ';');

    if (semi && strcmp(semi + 1, "?") == 0 && (n == 10 || n == 11 || n == 12)) {
        sprintf(what, "OSC %d;?", n);
        sprintf(r, "\033]%d;rgb:%s\033\\", n, n == 11 ? "0000/0000/0000" : "c0c0/c0c0/c0c0");
        reply(what, r);
    } else if (semi && strncmp(semi + 1, "?", 1) == 0) {
        sprintf(what, "OSC %d;? (other)", n);
        noAnswer(what);
    } else if (n == 4 && strstr(qbuf, ";?")) {
        noAnswer("OSC 4;N;?");
    }
}

static void dcsDone(void)
{
    char what[300];
    if (qbuf[0] == '+' && qbuf[1] == 'q') {
        sprintf(what, "DCS +q %.40s", qbuf + 2);
        reply(what, "\033P0+r\033\\");
    } else if (qbuf[0] == '$' && qbuf[1] == 'q') {
        sprintf(what, "DCS $q %.40s", qbuf + 2);
        reply(what, "\033P0$r\033\\");
    }
}

static void scan(const unsigned char *s, int n)
{
    int i, c;
    for (i = 0; i < n; i++) {
        c = s[i];
        switch (qs) {
        case S_GROUND:
            if (c == 033) qs = S_ESC;
            break;
        case S_ESC:
            qlen = 0; qbuf[0] = 0;
            if (c == '[') qs = S_CSI;
            else if (c == ']') qs = S_OSC;
            else if (c == 'P') qs = S_DCS;
            else if (c == '_' || c == '^' || c == 'X') qs = S_STR;
            else if (c == 033) qs = S_ESC;
            else qs = S_GROUND;
            break;
        case S_CSI:
            if (c >= 0x40 && c <= 0x7e) { csiDone(c); qs = S_GROUND; }
            else if (c == 033) qs = S_ESC;
            else if (c == 030 || c == 032) qs = S_GROUND;
            else if (c >= 0x20) qadd(c);
            break;
        case S_OSC:
            if (c == 007) { oscDone(); qs = S_GROUND; }
            else if (c == 033) qs = S_OSCESC;
            else qadd(c);
            break;
        case S_OSCESC:
            if (c == '\\') { oscDone(); qs = S_GROUND; }
            else { qs = S_ESC; i--; }
            break;
        case S_DCS:
            if (c == 033) qs = S_DCSESC;
            else qadd(c);
            break;
        case S_DCSESC:
            if (c == '\\') { dcsDone(); qs = S_GROUND; }
            else { qs = S_ESC; i--; }
            break;
        case S_STR:
            if (c == 033) qs = S_STRESC;
            break;
        case S_STRESC:
            if (c == '\\') qs = S_GROUND;
            else { qs = S_ESC; i--; }
            break;
        }
    }
}

/* ---- Output pump ---- */

static void addOut(const char *s, int n)
{
    if (olen + n > ocap) {
        ocap = (olen + n) * 2 + 65536;
        obuf = obuf ? realloc(obuf, ocap) : malloc(ocap);
        if (obuf == NULL) { fprintf(stderr, "ntrec: out of memory\n"); exit(1); }
    }
    memcpy(obuf + olen, s, n);
    olen += n;
}

/* Read what is there; wait at most ms for data. Returns 0, or -1 at child EOF. */
static int pump(long ms)
{
    fd_set rf;
    struct timeval tv;
    char buf[8192];
    int k;

    if (childDone) {
        if (ms > 0) usleep(ms * 1000L);
        return -1;
    }
    FD_ZERO(&rf);
    FD_SET(master, &rf);
    tv.tv_sec = ms / 1000;
    tv.tv_usec = (ms % 1000) * 1000;
    if (select(master + 1, &rf, NULL, NULL, &tv) <= 0) return 0;
    for (;;) {
        k = read(master, buf, sizeof(buf));
        if (k > 0) {
            write(outfd, buf, k);
            addOut(buf, k);
            lastOutMs = nowMs();
            fprintf(timf, "%ld %d\n", lastOutMs, k);
            fflush(timf);
            scan((unsigned char *)buf, k);
            if (overLimit()) return 0;  /* a child that never stops writing */
            continue;
        }
        if (k < 0 && (errno == EWOULDBLOCK || errno == EAGAIN)) return 0;
        if (k < 0 && errno == EINTR) continue;
        childDone = 1;
        logEv("child eof (read %s errno %ld)", k == 0 ? "0" : "-1", (long)errno);
        return -1;
    }
}

static int pumpFor(long ms)
{
    long end = clampEnd(nowMs() + ms);
    while (nowMs() < end) {
        if (pump(end - nowMs() > 100 ? 100 : end - nowMs()) < 0) return -1;
    }
    return 0;
}

static long findText(const char *t, int n)
{
    long i;
    for (i = omark; i + n <= olen; i++)
        if (memcmp(obuf + i, t, n) == 0) return i;
    return -1;
}

/* ---- Script ---- */

static int hexv(int c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

/* Decode C escapes in place; return the length. */
static int unescape(char *s)
{
    char *start = s, *o = s;
    while (*s) {
        if (*s != '\\' || s[1] == 0) { *o++ = *s++; continue; }
        s++;
        switch (*s) {
        case 'e': *o++ = 033; s++; break;
        case 'r': *o++ = '\r'; s++; break;
        case 'n': *o++ = '\n'; s++; break;
        case 't': *o++ = '\t'; s++; break;
        case 'b': *o++ = '\b'; s++; break;
        case 's': *o++ = ' '; s++; break;
        case 'x':
            if (hexv(s[1]) >= 0 && hexv(s[2]) >= 0) {
                *o++ = (char)(hexv(s[1]) * 16 + hexv(s[2]));
                s += 3;
            } else *o++ = *s++;
            break;
        default: *o++ = *s++; break;
        }
    }
    *o = 0;
    return (int)(o - start);
}

static void stopChild(void)
{
    int i;
    if (childPid <= 0 || childDone) return;
    kill(-childPid, SIGHUP);
    kill(childPid, SIGHUP);
    for (i = 0; i < 30 && !childDone; i++) pump(100);
    if (!childDone) {
        kill(-childPid, SIGKILL);
        kill(childPid, SIGKILL);
        logEv("child killed %s%ld", "", (long)childPid);
    }
}

static void finish(int status)
{
    union wait st;
    int r, n;

    stopChild();
    for (r = 0, n = 0; n < 20 && r != childPid; n++) {
        r = wait4(childPid, &st, WNOHANG, NULL);
        if (r != childPid) usleep(100000);
    }
    if (r == childPid)
        logEv("child status exit=%s%ld", "", WIFEXITED(st) ? (long)st.w_retcode : 128L + st.w_termsig);
    logEv("end status %s%ld", "", (long)status);
    fprintf(logf, "bytes %ld\n", olen);
    fclose(logf);
    fclose(timf);
    close(outfd);
    exit(status);
}

static void usage(void)
{
    fprintf(stderr, "usage: ntrec [-s COLSxROWS] [-u USER] [-d DIR] [-t TERM] [-e N=V]... [-a] [-w SECS] [-m SECS]\n"
                    "             -i SCRIPT -o OUT PROGRAM [ARGS...]\n");
    exit(1);
}

int main(int argc, char **argv)
{
    const char *user = NULL, *dir = NULL, *term = "xterm-256color", *script = NULL, *out = NULL;
    char *extra[MAXENV], *env[MAXENV + 16], *lines[MAXLINES];
    static char ehome[300], euser[80], elog[80], eterm[80], eshell[300], path[1100];
    int nextra = 0, nlines = 0, i = 1, n, prog, waitSecs = 10, maxSecs = 600, status = 0;
    struct passwd *pw = NULL;
    FILE *f;
    char line[4096];

    while (i < argc && argv[i][0] == '-') {
        if (strcmp(argv[i], "-s") == 0 && i + 1 < argc) {
            if (sscanf(argv[++i], "%dx%d", &cols, &rows) != 2) usage();
        } else if (strcmp(argv[i], "-u") == 0 && i + 1 < argc) user = argv[++i];
        else if (strcmp(argv[i], "-d") == 0 && i + 1 < argc) dir = argv[++i];
        else if (strcmp(argv[i], "-t") == 0 && i + 1 < argc) term = argv[++i];
        else if (strcmp(argv[i], "-e") == 0 && i + 1 < argc && nextra < MAXENV) extra[nextra++] = argv[++i];
        else if (strcmp(argv[i], "-i") == 0 && i + 1 < argc) script = argv[++i];
        else if (strcmp(argv[i], "-o") == 0 && i + 1 < argc) out = argv[++i];
        else if (strcmp(argv[i], "-w") == 0 && i + 1 < argc) waitSecs = atoi(argv[++i]);
        else if (strcmp(argv[i], "-m") == 0 && i + 1 < argc) maxSecs = atoi(argv[++i]);
        else if (strcmp(argv[i], "-a") == 0) answer = 1;
        else usage();
        i++;
    }
    if (i >= argc || script == NULL || out == NULL) usage();
    prog = i;

    f = fopen(script, "r");
    if (f == NULL) { perror(script); return 1; }
    while (nlines < MAXLINES && fgets(line, sizeof(line), f) != NULL) {
        n = strlen(line);
        while (n > 0 && (line[n - 1] == '\n' || line[n - 1] == '\r')) line[--n] = 0;
        if (n == 0 || line[0] == '#') continue;
        lines[nlines] = malloc(n + 1);
        strcpy(lines[nlines++], line);
    }
    fclose(f);

    /* Open the result files as the caller, before any drop to USER. */
    outfd = open(out, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (outfd < 0) { perror(out); return 1; }
    sprintf(line, "%.4000s.log", out);
    logf = fopen(line, "w");
    sprintf(line, "%.4000s.timing", out);
    timf = fopen(line, "w");
    if (logf == NULL || timf == NULL) { perror("ntrec: log"); return 1; }

    if (user) {
        pw = getpwnam(user);
        if (pw == NULL) { fprintf(stderr, "ntrec: no user %s\n", user); return 1; }
        if (initgroups(pw->pw_name, pw->pw_gid) < 0) perror("ntrec: initgroups");
        if (setgid(pw->pw_gid) < 0 || setuid(pw->pw_uid) < 0) { perror("ntrec: setuid"); return 1; }
    } else {
        pw = getpwuid(getuid());
        if (pw == NULL) { fprintf(stderr, "ntrec: no passwd entry\n"); return 1; }
    }
    if (dir == NULL) dir = pw->pw_dir;
    if (chdir(dir) < 0) { perror(dir); return 1; }

    n = 0;
    sprintf(ehome, "HOME=%.280s", pw->pw_dir);
    sprintf(euser, "USER=%.70s", pw->pw_name);
    sprintf(elog, "LOGNAME=%.70s", pw->pw_name);
    sprintf(eterm, "TERM=%.70s", term);
    sprintf(eshell, "SHELL=%.280s", access("/usr/local/bin/bash", X_OK) == 0 ? "/usr/local/bin/bash" : pw->pw_shell);
    strcpy(path, "PATH=/usr/local/bin:/bin:/usr/bin:/usr/ucb:/usr/etc");
    env[n++] = ehome; env[n++] = euser; env[n++] = elog; env[n++] = eterm;
    env[n++] = eshell; env[n++] = path;
    for (i = 0; i < nextra; i++) env[n++] = extra[i];
    env[n] = 0;

    signal(SIGPIPE, SIG_IGN);
    gettimeofday(&t0, NULL);
    deadlineMs = maxSecs * 1000L;
    master = nt_pty_spawn(rows, cols, argv[prog], argv + prog, env, &childPid, line);
    if (master < 0) { fprintf(stderr, "ntrec: %s\n", master == NT_PTY_NOFORK ? "fork failed" : master == NT_PTY_NOPIPE ? "pipe failed" : "no free pty"); return 1; }
    fprintf(logf, "start %s pid %d tty %s size %dx%d term %s answer %d\n",
            argv[prog], childPid, line, cols, rows, term, answer);
    fflush(logf);

    for (i = 0; i < nlines && status == 0; i++) {
        char *verb = lines[i], *arg = strchr(verb, ' ');
        if (arg) *arg++ = 0; else arg = "";
        if (overLimit()) break;
        if (strcmp(verb, "sleep") == 0) {
            logEv("sleep %s%ld", "", atol(arg));
            pumpFor(atol(arg));
        } else if (strcmp(verb, "send") == 0 || strcmp(verb, "send-alive") == 0) {
            char *t = malloc(strlen(arg) + 1);
            strcpy(t, arg);
            n = unescape(t);
            if (childDone && verb[4] == '-') logEv("send-alive skipped: child exited (line %s%ld)", "", (long)i);
            else if (childDone) { logEv("send after child exit (line %s%ld)", "", (long)i); status = 2; }
            else sendBytes(t, n, "script");
            free(t);
        } else if (strcmp(verb, "expect") == 0 || strcmp(verb, "idle") == 0) {
            char *sp = strrchr(arg, ' ');
            long secs, end, at = -1, ms = 0;
            if (sp == NULL) { logEv("bad line %s%ld", verb, (long)i); status = 1; break; }
            *sp = 0;
            secs = atol(sp + 1);
            end = clampEnd(nowMs() + secs * 1000L);
            if (verb[0] == 'e') {
                n = unescape(arg);
                while ((at = findText(arg, n)) < 0 && nowMs() < end && !childDone) pump(100);
                if (at < 0) at = findText(arg, n);
                if (at >= 0) {
                    omark = at + n;
                    logEv("expect ok (line %s%ld)", "", (long)i);
                } else {
                    logEv("expect TIMEOUT (line %s%ld)", "", (long)i);
                    fprintf(stderr, "ntrec: expect timeout at script line %d\n", i);
                    status = 2;
                }
            } else {
                ms = atol(arg);
                lastOutMs = nowMs();
                while (nowMs() - lastOutMs < ms && nowMs() < end && !childDone) pump(50);
                if (nowMs() - lastOutMs >= ms || childDone) logEv("idle ok (line %s%ld)", "", (long)i);
                else {
                    logEv("idle TIMEOUT (line %s%ld)", "", (long)i);
                    fprintf(stderr, "ntrec: idle timeout at script line %d\n", i);
                    status = 2;
                }
            }
        } else if (strcmp(verb, "resize") == 0) {
            if (sscanf(arg, "%d %d", &cols, &rows) != 2) { status = 1; break; }
            nt_pty_resize(master, rows, cols);
            sprintf(line, "%dx%d", cols, rows);
            logEv("resize %s", line, 0L);
        } else if (strcmp(verb, "exit") == 0) {
            long end = clampEnd(nowMs() + atol(arg) * 1000L);
            while (!childDone && nowMs() < end) pump(100);
            if (childDone) logEv("exit ok (line %s%ld)", "", (long)i);
            else {
                logEv("exit TIMEOUT (line %s%ld)", "", (long)i);
                fprintf(stderr, "ntrec: exit timeout at script line %d\n", i);
                status = 2;
            }
        } else {
            logEv("unknown verb %s (line %ld)", verb, (long)i);
            status = 1;
        }
    }
    if (status == 0 && !overLimit()) {
        long end = clampEnd(nowMs() + waitSecs * 1000L);
        while (!childDone && nowMs() < end) pump(100);
        if (!childDone) overLimit();
    }
    /* A wait that timed out at the deadline also counts as the limit. */
    if (limitHit || (status == 2 && overLimit())) {
        logEv("limit %s %ld s reached", "-m", (long)maxSecs);
        status = 2;
    }
    finish(status);
    return status;
}

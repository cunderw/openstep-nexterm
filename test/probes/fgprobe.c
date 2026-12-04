/*
 * fgprobe - M3.0 probe P2. Which call gives the foreground process group of a pty?
 *
 * It spawns the login shell (/usr/local/bin/bash, else /bin/sh) on a pty with
 * app/ntpty.c, writes "sleep 3\r", and reads the pgrp after 1 s (sleep runs) and
 * after 4 s more (the shell is idle again):
 *   - ioctl(master, TIOCGPGRP)
 *   - ioctl(slave, TIOCGPGRP), on the slave opened by name
 * tcgetpgrp() is declared in <bsd/unistd.h> but no guest library defines it
 * (ld: Undefined symbols: _tcgetpgrp), so this probe does not call it.
 * A call works when it gives a pgrp other than the shell's pid while sleep runs,
 * and the shell's pid when the shell is idle.
 *
 * Usage: fgprobe   (prints one line for each read, then "fgprobe: RESULT ...")
 * Build: cc -O -Wall -o fgprobe fgprobe.c ../../app/ntpty.c -I../../app
 */
#include <libc.h>
#include <sys/types.h>
#include <sys/ioctl.h>
#include <sys/time.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include "ntpty.h"

static int master = -1;

/* Read and drop the pty output for secs seconds, so that the shell does not block. */
static void drain(double secs)
{
    struct timeval tv;
    fd_set fds;
    char buf[1024];
    double end, now;

    gettimeofday(&tv, 0);
    end = tv.tv_sec + tv.tv_usec / 1e6 + secs;
    for (;;) {
        gettimeofday(&tv, 0);
        now = tv.tv_sec + tv.tv_usec / 1e6;
        if (now >= end) return;
        tv.tv_sec = (long)(end - now);
        tv.tv_usec = (long)((end - now - tv.tv_sec) * 1e6);
        FD_ZERO(&fds);
        FD_SET(master, &fds);
        if (select(master + 1, &fds, 0, 0, &tv) > 0) {
            if (read(master, buf, sizeof(buf)) <= 0 && errno != EWOULDBLOCK) return;
        }
    }
}

/* One line: what, the result of each call, and the verdict against the shell pid. */
static void report(const char *when, const char *call, int fd, int shell, int *fg)
{
    int g = -1, r;

    errno = 0;
    r = ioctl(fd, TIOCGPGRP, &g);
    if (r < 0) {
        printf("%-5s %-24s ret %d errno %d (%s)\n", when, call, r, errno, strerror(errno));
        *fg = -2;
        return;
    }
    printf("%-5s %-24s ret %d pgrp %d (%s)\n", when, call, r, g, g == shell ? "the shell" : "not the shell");
    *fg = g;
}

int main(int argc, char **argv)
{
    static char *env[] = { "TERM=dumb", "HOME=/tmp", "PATH=/bin:/usr/bin:/usr/ucb", 0 };
    char slave[32], *sargv[3];
    const char *shell = access("/usr/local/bin/bash", 1) == 0 ? "/usr/local/bin/bash" : "/bin/sh";
    int pid = 0, sfd, mBusy, mIdle, sBusy = -2, sIdle = -2;

    signal(SIGPIPE, SIG_IGN);
    sargv[0] = (char *)shell;
    sargv[1] = strcmp(shell, "/bin/sh") ? "--norc" : 0;
    sargv[2] = 0;
    master = nt_pty_spawn(24, 80, shell, sargv, env, &pid, slave);
    if (master < 0) { printf("fgprobe: no pty (%d)\n", master); return 1; }
    printf("fgprobe: shell %s pid %d on %s, master fd %d\n", shell, pid, slave, master);
    drain(2.0);   /* the shell starts and prints its prompt */
    write(master, "sleep 3\r", 8);
    drain(1.0);
    report("busy", "ioctl(master,TIOCGPGRP)", master, pid, &mBusy);
    sfd = open(slave, O_RDWR | O_NDELAY);
    if (sfd < 0) printf("busy  open(%s) errno %d (%s)\n", slave, errno, strerror(errno));
    else report("busy", "ioctl(slave,TIOCGPGRP)", sfd, pid, &sBusy);
    drain(4.0);
    report("idle", "ioctl(master,TIOCGPGRP)", master, pid, &mIdle);
    if (sfd >= 0) report("idle", "ioctl(slave,TIOCGPGRP)", sfd, pid, &sIdle);
    printf("fgprobe: RESULT master %s, slave %s\n",
           mBusy > 0 && mBusy != pid && mIdle == pid ? "WORKS" : "FAILS",
           sBusy > 0 && sBusy != pid && sIdle == pid ? "WORKS" : "FAILS");
    if (sfd >= 0) close(sfd);
    kill(pid, SIGHUP);
    close(master);
    return 0;
}

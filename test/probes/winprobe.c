/*
 * winprobe - M3.3 probe. Does the first open of a pty slave keep the window size that the
 * master set before it?
 *
 * nt_pty_spawn sets the size on the master before fork, and the child sets the same size
 * again on the slave after its open. A resize that the parent sends between the two is
 * lost (M3.2: a 20x24 pane's shell said "24 18"). The child's resize can go only when the
 * slave open keeps the master's size.
 *
 * For each case: open a free master, TIOCSWINSZ on the master, fork; the child detaches
 * from its tty, opens the slave (its first open), reads TIOCGWINSZ on the slave and sends
 * the result through a pipe. Cases:
 *   fresh   a pty that nobody opened since boot or since its last close
 *   reuse   the same pty again, after case 1 closed both sides
 *   open2   the parent opens the slave first, then sets the size on the master; the child's
 *           open is a second open (shows that a master TIOCSWINSZ reaches an open slave)
 *
 * Usage: winprobe   (one line for each case, then "winprobe: RESULT keeps|resets")
 * Build: cc -O -Wall -o winprobe winprobe.c
 */
#include <libc.h>
#include <sys/types.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>

static int openMaster(char *mpath)
{
    const char *banks = "pqrstuvwxyz", *digits = "0123456789abcdef";
    int b, d, m;

    strcpy(mpath, "/dev/ptyp0");
    for (b = 0; banks[b]; b++)
        for (d = 0; digits[d]; d++) {
            mpath[8] = banks[b];
            mpath[9] = digits[d];
            if ((m = open(mpath, O_RDWR | O_NDELAY)) >= 0) return m;
        }
    return -1;
}

static int setSize(int fd, int rows, int cols)
{
    struct winsize ws;
    memset(&ws, 0, sizeof(ws));
    ws.ws_row = rows;
    ws.ws_col = cols;
    return ioctl(fd, TIOCSWINSZ, &ws);
}

/* One case. Returns 1 when the child saw rows x cols on the slave. */
static int probe(const char *name, const char *mpath0, int rows, int cols, int keepSlave)
{
    char mpath[16], spath[16], buf[100];
    int m, s = -1, p[2], pid, n, r = 0, c = 0;
    union wait st;

    if (mpath0) {
        strcpy(mpath, mpath0);
        m = open(mpath, O_RDWR | O_NDELAY);
    } else m = openMaster(mpath);
    if (m < 0) { printf("%-6s no master (errno %d)\n", name, errno); return 0; }
    strcpy(spath, mpath);
    spath[5] = 't';
    if (keepSlave) s = open(spath, O_RDWR | O_NDELAY);
    if (setSize(m, rows, cols) < 0) printf("%-6s TIOCSWINSZ on the master: errno %d\n", name, errno);
    pipe(p);
    pid = fork();
    if (pid == 0) {
        int fd, sl;
        struct winsize ws;
        close(p[0]);
        fd = open("/dev/tty", O_RDWR);
        if (fd >= 0) { ioctl(fd, TIOCNOTTY, 0); close(fd); }
        setpgrp(0, 0);
        sl = open(spath, O_RDWR);
        memset(&ws, 0, sizeof(ws));
        if (sl < 0) sprintf(buf, "open errno %d", errno);
        else if (ioctl(sl, TIOCGWINSZ, &ws) < 0) sprintf(buf, "TIOCGWINSZ errno %d", errno);
        else sprintf(buf, "%d %d", ws.ws_row, ws.ws_col);
        write(p[1], buf, strlen(buf));
        _exit(0);
    }
    close(p[1]);
    n = read(p[0], buf, sizeof(buf) - 1);
    buf[n > 0 ? n : 0] = 0;
    close(p[0]);
    wait4(pid, &st, 0, 0);
    sscanf(buf, "%d %d", &r, &c);
    printf("%-6s %s: master set %d %d, child's slave open read \"%s\" (%s)\n", name, spath,
           rows, cols, buf, r == rows && c == cols ? "kept" : "NOT kept");
    if (s >= 0) close(s);
    close(m);
    return r == rows && c == cols;
}

int main(int argc, char **argv)
{
    char mpath[16];
    int m, ok = 1;

    /* Find the pty that case "fresh" will get, so that case "reuse" opens the same one. */
    m = openMaster(mpath);
    if (m < 0) { printf("winprobe: no pty\n"); return 1; }
    close(m);
    ok &= probe("fresh", mpath, 33, 77, 0);
    ok &= probe("reuse", mpath, 31, 71, 0);
    ok &= probe("open2", mpath, 29, 65, 1);
    printf("winprobe: RESULT %s\n", ok ? "keeps" : "resets");
    return 0;
}

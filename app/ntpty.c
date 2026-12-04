/*
 * ntpty - pty helper for NeXTerm spikes (C89, OPENSTEP 4.2).
 * Sequence from openstep-qemu-env OpenStepVirtioServices pty-native.c.
 *
 *   int nt_pty_spawn(rows, cols, path, argv, envp, &pid, slavename)
 *     Opens the first free /dev/pty[p-z][0-f] master (non-blocking),
 *     forks, makes the slave the child's controlling tty, sets the window
 *     size, dup2s it to 0/1/2 and execs path. Returns the master fd,
 *     NT_PTY_NOPTY (-1) when no pty is free, NT_PTY_NOFORK (-2) when fork
 *     fails, or NT_PTY_NOPIPE (-3) when pipe fails (errno is kept).
 *     The first open of a slave sets its window size to 0x0 (test/probes/winprobe.c),
 *     so the child must set the size after its open. The parent waits until the child
 *     has done that (the child closes a pipe). A resize that the caller sends after
 *     this function returns then always comes last (M3.2: without the wait a pane's
 *     shell kept its spawn size after a split at once).
 *   int nt_pty_resize(master, rows, cols)   TIOCSWINSZ on the master.
 */
#include <libc.h>
#include <sys/types.h>
#include <sys/ioctl.h>
#include <fcntl.h>
#include <signal.h>
#include <string.h>
#include <stdio.h>
#include <errno.h>
#include "ntpty.h"

int nt_pty_resize(int master, int rows, int cols)
{
    struct winsize ws;
    memset(&ws, 0, sizeof(ws));
    ws.ws_row = rows;
    ws.ws_col = cols;
    return ioctl(master, TIOCSWINSZ, &ws);
}

int nt_pty_spawn(int rows, int cols, const char *path, char **argv, char **envp,
                 int *pidOut, char *slaveName)
{
    const char *banks = "pqrstuvwxyz", *digits = "0123456789abcdef";
    char mpath[16], spath[16];
    int master = -1, b, d, pid, fl, syncfd[2];
    char c;

    strcpy(mpath, "/dev/ptyp0");
    for (b = 0; banks[b] && master < 0; b++) {
        for (d = 0; digits[d]; d++) {
            mpath[8] = banks[b];
            mpath[9] = digits[d];
            master = open(mpath, O_RDWR | O_NDELAY);
            if (master >= 0) break;
        }
    }
    if (master < 0) return NT_PTY_NOPTY;
    strcpy(spath, mpath);
    spath[5] = 't';
    if (slaveName) strcpy(slaveName, spath);
    fl = fcntl(master, F_GETFL, 0);
    fcntl(master, F_SETFL, fl | O_NDELAY);
    fcntl(master, F_SETFD, 1);
    nt_pty_resize(master, rows, cols);

    if (pipe(syncfd) < 0) { int e = errno; close(master); errno = e; return NT_PTY_NOPIPE; }
    pid = fork();
    if (pid < 0) {
        int e = errno;
        close(master); close(syncfd[0]); close(syncfd[1]);
        errno = e;
        return NT_PTY_NOFORK;
    }
    if (pid == 0) {
        int fd, slave, grp, i, local;
        struct sgttyb sg;

        signal(SIGPIPE, SIG_DFL); signal(SIGINT, SIG_DFL); signal(SIGQUIT, SIG_DFL);
        signal(SIGTERM, SIG_DFL); signal(SIGHUP, SIG_DFL); signal(SIGCHLD, SIG_DFL);
        signal(SIGTSTP, SIG_DFL); signal(SIGTTIN, SIG_DFL); signal(SIGTTOU, SIG_DFL);
        signal(SIGWINCH, SIG_DFL);
        close(syncfd[0]);
        fd = open("/dev/tty", O_RDWR);
        if (fd >= 0) { ioctl(fd, TIOCNOTTY, 0); close(fd); }
        setpgrp(0, 0);
        slave = open(spath, O_RDWR);
        if (slave < 0) _exit(126);
        grp = getpid();
        setpgrp(0, grp);
        ioctl(slave, TIOCSPGRP, &grp);
        if (ioctl(slave, TIOCGETP, &sg) == 0) {
            sg.sg_flags = (sg.sg_flags & ~(RAW | CBREAK)) | ECHO | CRMOD;
            ioctl(slave, TIOCSETP, &sg);
        }
        if (ioctl(slave, TIOCLGET, &local) == 0) {
            /* 8-bit input and output in cooked mode (UTF-8): LPASS8 alone leaves
               output at 7 bits ("stty everything" shows -pass8out). */
            local |= LPASS8 | LPASS8OUT;
            ioctl(slave, TIOCLSET, &local);
        }
        nt_pty_resize(slave, rows, cols);
        close(syncfd[1]);   /* the parent may resize now */
        for (i = 0; i < 3; i++) dup2(slave, i);
        for (i = 3; i < getdtablesize(); i++) close(i);
        execve((char *)path, argv, envp);
        _exit(127);
    }
    /* EOF when the child has set the size (or has exited: no slave). */
    close(syncfd[1]);
    while (read(syncfd[0], &c, 1) < 0 && errno == EINTR) ;
    close(syncfd[0]);
    *pidOut = pid;
    return master;
}

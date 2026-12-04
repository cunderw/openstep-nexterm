#ifndef NTPTY_H
#define NTPTY_H
/* nt_pty_spawn returns the master fd, NT_PTY_NOPTY when no pty is free,
   NT_PTY_NOFORK when fork fails, or NT_PTY_NOPIPE when pipe fails (errno tells why). */
#define NT_PTY_NOPTY  (-1)
#define NT_PTY_NOFORK (-2)
#define NT_PTY_NOPIPE (-3)
int nt_pty_spawn(int rows, int cols, const char *path, char **argv, char **envp,
                 int *pidOut, char *slaveName);
int nt_pty_resize(int master, int rows, int cols);
#endif

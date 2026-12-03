#ifndef NTPTY_H
#define NTPTY_H
int nt_pty_spawn(int rows, int cols, const char *path, char **argv, char **envp,
                 int *pidOut, char *slaveName);
int nt_pty_resize(int master, int rows, int cols);
#endif

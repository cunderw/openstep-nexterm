/*
 * nxlaunch - start a GUI program in a user's desktop login from root
 * (guest agent, telnet, ssh, cron). Spike code for NeXTerm.
 *
 * A process from the guest agent is outside the desktop's Mach subset
 * bootstrap, so it cannot reach the window server's per-login services
 * (pbs, Workspace). nxlaunch takes the bootstrap port of USER's
 * Workspace task, becomes USER, detaches from the caller (so the agent
 * does not kill it at call end) and execs the program.
 *
 * Usage (as root):
 *   nxlaunch [-u USER] [-o LOG] [-p PIDFILE] [-f] PROGRAM [ARGS...]
 *     PROGRAM may be a path to an executable or to a Foo.app wrapper
 *     (then Foo.app/Foo is run).
 *     -u USER     desktop user (default: me)
 *     -o LOG      stdout+stderr of the program (default: /dev/null)
 *     -p PIDFILE  write the program pid to PIDFILE (written to PIDFILE.tmp,
 *                 then renamed, so a reader never sees a partial file)
 *     -f          foreground: do not detach, wait and return exit status.
 *                 nxlaunch removes PIDFILE when the program ends.
 *   nxlaunch -k PIDFILE [-t SECS]
 *     send SIGTERM to the pid in PIDFILE, wait up to SECS (default 5)
 *     then SIGKILL. Prints "stopped PID" or "killed PID".
 *
 * Build: cc -O -o nxlaunch nxlaunch.c
 */
#include <mach/mach.h>
#include <sys/types.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <pwd.h>
#include <fcntl.h>
#include <libc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <signal.h>

extern port_t bootstrap_port;
extern char **environ;

/* OPENSTEP libc has no putenv/setenv: build the child environment here. */
static char *env[256];

static void buildEnv(struct passwd *pw)
{
    static char home[300], user[80], logname[80];
    char **e;
    int n = 0;

    sprintf(home, "HOME=%s", pw->pw_dir);
    sprintf(user, "USER=%s", pw->pw_name);
    sprintf(logname, "LOGNAME=%s", pw->pw_name);
    env[n++] = home;
    env[n++] = user;
    env[n++] = logname;
    env[n++] = "PATH=/usr/local/bin:/bin:/usr/bin:/usr/ucb:/usr/etc";
    for (e = environ; *e && n < 250; e++) {
        if (strncmp(*e, "HOME=", 5) == 0 || strncmp(*e, "USER=", 5) == 0 ||
            strncmp(*e, "LOGNAME=", 8) == 0 || strncmp(*e, "PATH=", 5) == 0)
            continue;
        env[n++] = *e;
    }
    env[n] = 0;
}

/* Return the pid of USER's Workspace, or 0 if USER has no desktop login. */
static int findWorkspace(const char *user)
{
    FILE *p = popen("/bin/ps -axu", "r");
    char line[1024], name[64];
    int pid, found = 0;

    if (p == NULL) return 0;
    while (fgets(line, sizeof(line), p) != NULL) {
        int n = strlen(line);
        while (n > 0 && (line[n - 1] == '\n' || line[n - 1] == ' ')) line[--n] = 0;
        if (sscanf(line, "%63s %d", name, &pid) != 2) continue;
        if (strcmp(name, user) != 0) continue;
        if (n >= 10 && strcmp(line + n - 10, "/Workspace") == 0) found = pid;
    }
    pclose(p);
    return found;
}

static int joinSession(int pid)
{
    task_t task;
    port_t port;

    if (task_by_unix_pid(task_self(), pid, &task) != KERN_SUCCESS) {
        fprintf(stderr, "nxlaunch: task_by_unix_pid(%d) failed (need root)\n", pid);
        return -1;
    }
    if (task_get_bootstrap_port(task, &port) != KERN_SUCCESS) {
        fprintf(stderr, "nxlaunch: cannot get bootstrap port of %d\n", pid);
        return -1;
    }
    if (task_set_bootstrap_port(task_self(), port) != KERN_SUCCESS) {
        fprintf(stderr, "nxlaunch: cannot set bootstrap port\n");
        return -1;
    }
    bootstrap_port = port;
    return 0;
}

static int becomeUser(struct passwd *pw)
{
    if (initgroups(pw->pw_name, pw->pw_gid) < 0) perror("nxlaunch: initgroups");
    if (setgid(pw->pw_gid) < 0 || setuid(pw->pw_uid) < 0) {
        perror("nxlaunch: setuid");
        return -1;
    }
    buildEnv(pw);
    chdir(pw->pw_dir);
    return 0;
}

/* Write pid to path atomically: PATH.tmp, then rename. Runs as root. */
static int writePidfile(const char *path, int pid)
{
    char tmp[1100];
    FILE *f;

    sprintf(tmp, "%.1000s.tmp", path);
    unlink(tmp);
    f = fopen(tmp, "w");
    if (f == NULL) { perror(tmp); return -1; }
    fprintf(f, "%d\n", pid);
    if (fclose(f) != 0 || rename(tmp, path) < 0) {
        perror(path);
        unlink(tmp);
        return -1;
    }
    return 0;
}

static int killFromPidfile(const char *path, int secs)
{
    FILE *f = fopen(path, "r");
    int pid = 0, i;

    if (f == NULL) { perror(path); return 1; }
    fscanf(f, "%d", &pid);
    fclose(f);
    if (pid <= 1) { fprintf(stderr, "nxlaunch: bad pid in %s\n", path); return 1; }
    if (kill(pid, SIGTERM) < 0) {
        if (errno == ESRCH) { printf("gone %d\n", pid); unlink(path); return 0; }
        perror("nxlaunch: kill");
        return 1;
    }
    for (i = 0; i < secs * 10; i++) {
        usleep(100000);
        if (kill(pid, 0) < 0 && errno == ESRCH) {
            printf("stopped %d\n", pid);
            unlink(path);
            return 0;
        }
    }
    kill(pid, SIGKILL);
    printf("killed %d\n", pid);
    unlink(path);
    return 0;
}

static void usage(void)
{
    fprintf(stderr,
        "usage: nxlaunch [-u USER] [-o LOG] [-p PIDFILE] [-f] PROGRAM [ARGS...]\n"
        "       nxlaunch -k PIDFILE [-t SECS]\n");
    exit(64);
}

int main(int argc, char **argv)
{
    const char *user = "me", *log = "/dev/null", *pidfile = NULL, *killfile = NULL;
    int fg = 0, secs = 5, i = 1, ws, fd, child = 0;
    struct passwd *pw;
    static char prog[1024];

    while (i < argc && argv[i][0] == '-') {
        if (strcmp(argv[i], "-u") == 0 && i + 1 < argc) user = argv[++i];
        else if (strcmp(argv[i], "-o") == 0 && i + 1 < argc) log = argv[++i];
        else if (strcmp(argv[i], "-p") == 0 && i + 1 < argc) pidfile = argv[++i];
        else if (strcmp(argv[i], "-k") == 0 && i + 1 < argc) killfile = argv[++i];
        else if (strcmp(argv[i], "-t") == 0 && i + 1 < argc) secs = atoi(argv[++i]);
        else if (strcmp(argv[i], "-f") == 0) fg = 1;
        else usage();
        i++;
    }
    if (killfile) return killFromPidfile(killfile, secs);
    if (i >= argc) usage();

    /* Foo.app -> Foo.app/Foo */
    strncpy(prog, argv[i], sizeof(prog) - 200);
    {
        int n = strlen(prog);
        while (n > 1 && prog[n - 1] == '/') prog[--n] = 0;
        if (n > 4 && strcmp(prog + n - 4, ".app") == 0) {
            char *base = strrchr(prog, '/');
            char name[200];
            base = base ? base + 1 : prog;
            strncpy(name, base, sizeof(name) - 1);
            name[sizeof(name) - 1] = 0;
            name[strlen(name) - 4] = 0;
            strcat(prog, "/");
            strcat(prog, name);
        }
    }
    if (access(prog, X_OK) < 0) { perror(prog); return 1; }

    pw = getpwnam(user);
    if (pw == NULL) { fprintf(stderr, "nxlaunch: no user %s\n", user); return 1; }
    ws = findWorkspace(user);
    if (ws <= 0) { fprintf(stderr, "nxlaunch: %s has no desktop login\n", user); return 1; }

    if (pidfile) unlink(pidfile);
    fflush(stdout);
    fflush(stderr);
    if (!fg) {
        /* Leave the caller's process group and tty, so the agent cannot kill us. */
        child = fork();
        if (child < 0) { perror("nxlaunch: fork"); return 1; }
        if (child > 0) {
            /* Parent: the first child exits at once, with status 1 if its fork failed. */
            union wait st;
            int pid = 0;
            while (wait4(child, &st, 0, NULL) < 0 && errno == EINTR) ;
            if (!WIFEXITED(st) || st.w_retcode != 0) return 1;
            if (pidfile == NULL) { printf("launched (Workspace %d)\n", ws); return 0; }
            /* Give the grandchild time to write the pidfile. */
            for (i = 0; i < 50 && access(pidfile, 0) < 0; i++) usleep(100000);
            {
                FILE *f = fopen(pidfile, "r");
                if (f) { fscanf(f, "%d", &pid); fclose(f); }
            }
            if (pid <= 0) {
                fprintf(stderr, "nxlaunch: no pid in %s: the program did not start\n", pidfile);
                return 1;
            }
            printf("launched %d (Workspace %d)\n", pid, ws);
            return 0;
        }
        setpgrp(0, getpid());     /* OPENSTEP libc has no setsid() */
        fd = open("/dev/tty", O_RDWR);
        if (fd >= 0) { ioctl(fd, TIOCNOTTY, 0); close(fd); }
        child = fork();
        if (child < 0) { perror("nxlaunch: fork"); _exit(1); }
        if (child > 0) _exit(0);
    }

    if (joinSession(ws) < 0) _exit(1);
    if (fg) {
        /* The parent stays root, writes the program pid and waits. */
        child = fork();
        if (child < 0) { perror("nxlaunch: fork"); return 1; }
        if (child > 0) {
            union wait st;
            if (pidfile && writePidfile(pidfile, child) < 0) {
                kill(child, SIGTERM);
                return 1;
            }
            while (wait4(child, &st, 0, NULL) < 0 && errno == EINTR) ;
            if (pidfile) unlink(pidfile);
            return WIFEXITED(st) ? st.w_retcode : 128 + st.w_termsig;
        }
    } else if (pidfile && writePidfile(pidfile, getpid()) < 0) {
        _exit(1);
    }
    if (becomeUser(pw) < 0) _exit(1);

    fd = open("/dev/null", O_RDONLY);
    if (fd >= 0) { dup2(fd, 0); if (fd > 0) close(fd); }
    if (!fg || strcmp(log, "/dev/null") != 0) {
        fd = open(log, O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (fd >= 0) { dup2(fd, 1); dup2(fd, 2); if (fd > 2) close(fd); }
    }
    for (fd = 3; fd < getdtablesize(); fd++) close(fd);
    signal(SIGHUP, SIG_DFL);
    signal(SIGTERM, SIG_DFL);

    argv[i] = prog;
    execve(prog, argv + i, env);
    perror(prog);
    _exit(127);
    return 127;
}

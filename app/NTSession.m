/*
 * NTSession.m: pty spawn (ntpty.c), and reads in the AppKit run loop.
 *
 * readInBackgroundAndNotify crashes on a pty (spike 3). So the session asks
 * for waitForDataInBackgroundAndNotify, then reads the non-blocking master
 * until EWOULDBLOCK, at most 64 KB for each notification.
 * A read of -1 with EIO (or 0) means that the child has gone.
 */
#import "NTSession.h"
#include <libc.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <sys/ioctl.h>
#include <pwd.h>
#include <errno.h>
#include <signal.h>
#include <string.h>
#include "ntpty.h"

#define READ_CAP 65536

extern char **environ;

double NTNow(void)
{
    struct timeval tv;
    gettimeofday(&tv, 0);
    return tv.tv_sec + tv.tv_usec / 1e6;
}

/* Environment for the child: ours first, then the app's own without the ones we set. */
static char **childEnv(struct passwd *pw, const char *shell, const char *term)
{
    static const char *drop[] = { "TERM=", "TERMCAP=", "COLORTERM=", "TERM_PROGRAM=", "HOME=",
        "USER=", "LOGNAME=", "SHELL=", "PATH=", "LINES=", "COLUMNS=", "NEXTERM_", 0 };
    static char *env[256];
    static char home[1100], user[300], logname[300], sh[1100], termv[64];
    char **e;
    int n = 0, i, skip;

    sprintf(home, "HOME=%.1000s", pw ? pw->pw_dir : "/");
    sprintf(user, "USER=%.250s", pw ? pw->pw_name : "me");
    sprintf(logname, "LOGNAME=%.250s", pw ? pw->pw_name : "me");
    sprintf(sh, "SHELL=%.1000s", shell);
    sprintf(termv, "TERM=%.50s", term && term[0] ? term : "xterm-256color");
    env[n++] = termv;
    env[n++] = "COLORTERM=truecolor";
    env[n++] = "TERM_PROGRAM=NeXTerm";
    env[n++] = home;
    env[n++] = user;
    env[n++] = logname;
    env[n++] = sh;
    env[n++] = "PATH=/usr/local/bin:/bin:/usr/bin:/usr/ucb:/usr/etc";
    for (e = environ; *e && n < 250; e++) {
        for (skip = 0, i = 0; drop[i]; i++)
            if (strncmp(*e, drop[i], strlen(drop[i])) == 0) skip = 1;
        if (!skip) env[n++] = *e;
    }
    env[n] = 0;
    return env;
}

@interface NTSession (Private)
- (void)flush;
@end

@implementation NTSession

- (id)initWithCols:(int)c rows:(int)r client:(id)cl
{
    [super init];
    term = nt_new(c, r);
    master = -1;
    client = cl;
    pending = [[NSMutableData alloc] init];
    if (!term) { [self release]; return nil; }
    return self;
}

- (void)dealloc
{
    [self close];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [handle release];
    [pending release];
    nt_free(term);
    [super dealloc];
}

static BOOL failSpawn;

+ (void)failNextSpawn { failSpawn = YES; }

- (BOOL)start:(NSString **)why
{
    return [self start:why command:nil term:nil];
}

- (BOOL)start:(NSString **)why command:(NSString *)cmd term:(NSString *)termName
{
    struct passwd *pw = getpwuid(getuid());
    static char shell[1024], argv0[1100], command[4096], termc[64];
    const char *base, *path;
    char *argv[4];

    strcpy(shell, (pw && pw->pw_shell && pw->pw_shell[0]) ? pw->pw_shell : "/bin/sh");
    termc[0] = 0;
    if (termName) strncat(termc, [termName cString], sizeof(termc) - 1);
    if (cmd && [cmd length] > 0) {   /* the profile's Command: /bin/sh -c COMMAND */
        command[0] = 0;
        strncat(command, [cmd cString], sizeof(command) - 1);
        path = "/bin/sh";
        argv[0] = "sh";
        argv[1] = "-c";
        argv[2] = command;
        argv[3] = 0;
    } else {
        path = shell;
        base = strrchr(shell, '/');
        sprintf(argv0, "-%s", base ? base + 1 : shell);   /* a login shell */
        argv[0] = argv0;
        argv[1] = 0;
    }
    if (pw && pw->pw_dir) chdir(pw->pw_dir);
    signal(SIGPIPE, SIG_IGN);
    if (failSpawn) {   /* the hook's fail-next-spawn: as if every pty were in use */
        failSpawn = NO;
        master = NT_PTY_NOPTY;
    } else
        master = nt_pty_spawn(nt_rows(term), nt_cols(term), path, argv, childEnv(pw, shell, termc), &pid, 0);
    if (master < 0) {
        if (why && (master == NT_PTY_NOFORK || master == NT_PTY_NOPIPE))
            *why = [NSString stringWithFormat:@"Cannot start the shell: %s failed (%s).",
                master == NT_PTY_NOPIPE ? "pipe" : "fork", strerror(errno)];
        else if (why)
            *why = @"No free pseudo-terminal: every /dev/pty device is in use.";
        master = -1;
        return NO;
    }
    handle = [[NSFileHandle alloc] initWithFileDescriptor:master closeOnDealloc:NO];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(dataReady:)
        name:NSFileHandleDataAvailableNotification object:handle];
    [handle waitForDataInBackgroundAndNotify];
    return YES;
}

- (nt_term *)term { return term; }
- (BOOL)ended { return ended; }

- (BOOL)hasRunningJob
{
    int g = -1;
    if (ended || master < 0 || pid <= 0) return NO;
    if (ioctl(master, TIOCGPGRP, &g) < 0) return NO;
    return g > 0 && g != pid;
}
- (int)pid { return pid; }
- (int)masterFd { return master; }
- (unsigned int)pendingBytes { return [pending length]; }
- (unsigned long)bytesIn { return bytesIn; }
- (unsigned long)readCalls { return readCalls; }
- (double)lastDataTime { return lastDataTime; }

/* Shells of closed sessions that were not reaped at the close. No event of their own comes
   later (the session is gone), so a timer reaps them. A HUP-ignoring shell can live on for
   a long time after its window closed. */
#define MAX_REAP 64
static int reapPids[MAX_REAP], nReap;
static NSTimer *reapTimer;

/* Reap every exited child, not only ours, then forget the listed pids that are gone. */
static void reapChildren(void)
{
    union wait st;
    int i, r;
    while (wait4(-1, &st, WNOHANG, 0) > 0) ;
    for (i = 0; i < nReap; ) {
        r = wait4(reapPids[i], &st, WNOHANG, 0);
        if (r == 0 || (r < 0 && errno == EINTR)) i++;
        else reapPids[i] = reapPids[--nReap];   /* reaped now, or before (ECHILD) */
    }
}

+ (void)reapTick:(NSTimer *)t
{
    reapChildren();
    if (nReap == 0) { [reapTimer invalidate]; [reapTimer release]; reapTimer = nil; }
}

- (void)childGone
{
    if (ended) return;
    ended = 1;
    reapChildren();
    [flushTimer invalidate];
    [flushTimer release];
    flushTimer = nil;
    [client sessionDidEnd:self];
}

- (void)sendReplies
{
    char buf[512];
    int n;
    while ((n = nt_reply(term, buf, sizeof(buf))) > 0) [self write:buf length:n];
}

- (void)dataReady:(NSNotification *)note
{
    static char buf[16384];
    int r, total = 0;

    if (ended) return;
    for (;;) {
        r = read(master, buf, sizeof(buf));
        readCalls++;
        if (r > 0) {
            nt_feed(term, buf, r);
            bytesIn += r;
            total += r;
            if (total >= READ_CAP) break;
            continue;
        }
        if (r < 0 && errno == EWOULDBLOCK) break;
        if (r < 0 && errno == EINTR) continue;
        if (total > 0) [client sessionDidReceiveData:self];
        [self childGone];
        return;
    }
    if (total > 0) {
        lastDataTime = NTNow();
        [self sendReplies];
        [client sessionDidReceiveData:self];
    }
    if (!ended) [handle waitForDataInBackgroundAndNotify];
}

- (void)flush
{
    int r;
    while ([pending length] > 0) {
        r = write(master, [pending bytes], [pending length]);
        if (r > 0) {
            char *p = [pending mutableBytes];
            int left = [pending length] - r;
            memmove(p, p + r, left);
            [pending setLength:left];
            continue;
        }
        if (r < 0 && errno == EINTR) continue;
        break;   /* EWOULDBLOCK: try again on the timer */
    }
    if ([pending length] == 0) { [flushTimer invalidate]; [flushTimer release]; flushTimer = nil; }
    else if (!flushTimer)   /* retained: we invalidate it later through this pointer */
        flushTimer = [[NSTimer scheduledTimerWithTimeInterval:0.01 target:self
            selector:@selector(flushTick:) userInfo:nil repeats:YES] retain];
}

- (void)flushTick:(NSTimer *)t { if (!ended) [self flush]; }

- (void)write:(const char *)buf length:(int)n
{
    if (ended || master < 0 || n <= 0) return;
    [pending appendBytes:buf length:n];
    [self flush];
}

- (void)resizeCols:(int)c rows:(int)r
{
    if (c == nt_cols(term) && r == nt_rows(term)) return;
    if (nt_resize(term, c, r) != 0) return;
    if (master >= 0) nt_pty_resize(master, r, c);
}

- (void)hangup
{
    if (!ended && pid > 0) kill(pid, SIGHUP);
}

- (void)close
{
    [flushTimer invalidate];
    [flushTimer release];
    flushTimer = nil;
    [pending setLength:0];
    client = nil;
    if (handle)
        [[NSNotificationCenter defaultCenter] removeObserver:self
            name:NSFileHandleDataAvailableNotification object:handle];
    [self hangup];
    ended = 1;
    if (master >= 0) {
        if (handle) [handle closeFile];
        else close(master);
        master = -1;
        if (pid > 0 && nReap < MAX_REAP) reapPids[nReap++] = pid;
    }
    reapChildren();
    if (nReap > 0 && !reapTimer)   /* retained: invalidated through this pointer */
        reapTimer = [[NSTimer scheduledTimerWithTimeInterval:0.5 target:[NTSession class]
            selector:@selector(reapTick:) userInfo:nil repeats:YES] retain];
}

@end

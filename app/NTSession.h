/*
 * NTSession: one child process on a pty, and the core terminal that it drives.
 */
#import <Foundation/Foundation.h>
#include "nt.h"

@class NTSession;

@protocol NTSessionClient
- (void)sessionDidReceiveData:(NTSession *)s;   /* new bytes went into the core */
- (void)sessionDidEnd:(NTSession *)s;           /* the child exited (pty EOF or EIO) */
@end

@interface NTSession : NSObject
{
    nt_term *term;
    int master, pid, ended;
    NSFileHandle *handle;
    id client;
    NSMutableData *pending;      /* bytes that the pty did not take yet */
    NSTimer *flushTimer;
    /* stats */
    unsigned long bytesIn;
    unsigned long readCalls;
    double lastDataTime;
}
- (id)initWithCols:(int)c rows:(int)r client:(id)cl;
/* Starts the login shell. Returns NO and puts the reason in *why when no pty is free. */
- (BOOL)start:(NSString **)why;
/* The same with a profile's Command and Term (M4.3): an empty or nil command starts the login
   shell, else /bin/sh -c COMMAND; term (nil: xterm-256color) goes into TERM. */
- (BOOL)start:(NSString **)why command:(NSString *)cmd term:(NSString *)termName;
- (nt_term *)term;
- (void)write:(const char *)buf length:(int)n;
- (void)resizeCols:(int)c rows:(int)r;
- (void)hangup;
/* Ends the session for good: stops the flush timer, drops the pending bytes, forgets the
   client, hangs up the child, closes the master and reaps exited children. A window must
   call it at close: the flush timer retains the session. Safe to call more than once. */
- (void)close;
- (BOOL)ended;
/* YES when the foreground process group of the pty is not the shell: a program runs
   (vim, top, sleep). ioctl(master, TIOCGPGRP): tcgetpgrp is in no guest library (M3.0
   probe P2). NO for an ended session, a closed master or a failed ioctl. */
- (BOOL)hasRunningJob;
/* Test hook (fail-next-spawn): the next -start: fails as "no free pty", as a real
   NT_PTY_NOPTY does. */
+ (void)failNextSpawn;
- (int)pid;
- (int)masterFd;
- (unsigned int)pendingBytes;   /* bytes waiting for room in the pty input queue */
- (unsigned long)bytesIn;
- (unsigned long)readCalls;
- (double)lastDataTime;
@end

double NTNow(void);

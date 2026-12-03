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
- (nt_term *)term;
- (void)write:(const char *)buf length:(int)n;
- (void)resizeCols:(int)c rows:(int)r;
- (void)hangup;
- (BOOL)ended;
- (int)pid;
- (int)masterFd;
- (unsigned int)pendingBytes;   /* bytes waiting for room in the pty input queue */
- (unsigned long)bytesIn;
- (unsigned long)readCalls;
- (double)lastDataTime;
@end

double NTNow(void);

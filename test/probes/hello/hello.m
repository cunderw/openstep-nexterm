/*
 * hello - spike 1 test app. Opens one titled window, logs to stderr,
 * and quits when the file QUITFILE appears (default /tmp/quit-hello).
 * Build: gnumake (Makefile with pb_makefiles/app.make; no nib).
 */
#import <AppKit/AppKit.h>
#include <libc.h>
#include <stdio.h>

static const char *quitFile = "/tmp/quit-hello";

@interface Ctl : NSObject
- (void)tick:(NSTimer *)t;
@end

@implementation Ctl
- (void)applicationDidFinishLaunching:(NSNotification *)n
{
    NSWindow *w = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(200, 300, 360, 120)
        styleMask:NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask
        backing:NSBackingStoreBuffered defer:NO];
    NSTextField *t = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 40, 320, 30)];
    [t setStringValue:@"NeXTerm spike 1: hello"];
    [t setEditable:NO];
    [[w contentView] addSubview:t];
    [w setTitle:@"Spike Hello"];
    [w makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    fprintf(stderr, "hello: launched pid %d uid %d\n", getpid(), getuid());
    fflush(stderr);
    [NSTimer scheduledTimerWithTimeInterval:0.5 target:self
        selector:@selector(tick:) userInfo:nil repeats:YES];
}
- (void)tick:(NSTimer *)t
{
    if (access(quitFile, 0) == 0) {
        unlink(quitFile);
        fprintf(stderr, "hello: quit file seen, terminating\n");
        fflush(stderr);
        [NSApp terminate:nil];
    }
}
@end

int main(int argc, char **argv)
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    /* Workspace starts an app with "-MachLaunch N N": take only a non-option argument. */
    if (argc > 1 && argv[1][0] != '-') quitFile = argv[1];
    [NSApplication sharedApplication];
    [NSApp setDelegate:[[Ctl alloc] init]];
    [NSApp run];
    [pool release];
    return 0;
}

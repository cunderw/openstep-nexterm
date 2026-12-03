/*
 * NTWindowController.m: window, title, bell, focus, and resize in cell steps.
 */
#import "NTWindowController.h"
#include <string.h>

#define MIN_COLS 20
#define MIN_ROWS 5
#define STYLE (NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask | NSResizableWindowMask)

static NSString *utf8String(const char *s)
{
    NSData *d = [NSData dataWithBytes:s length:strlen(s)];
    NSString *str = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    return str ? [str autorelease] : [NSString stringWithCString:s];
}

@implementation NTWindowController

- (id)initWithCols:(int)c rows:(int)r delegate:(id)d
{
    NSRect content, screen = [[NSScreen mainScreen] frame];
    NSSize cell = [NTTermView cellSize];

    [super init];
    delegate = d;
    session = [[NTSession alloc] initWithCols:c rows:r client:self];
    if (!session) { [self release]; return nil; }
    view = [[NTTermView alloc] initWithSession:session];
    content = NSMakeRect(0, 0, c * cell.width, r * cell.height);
    window = [[NSWindow alloc] initWithContentRect:content styleMask:STYLE
        backing:NSBackingStoreBuffered defer:NO];
    [window setReleasedWhenClosed:NO];
    [window setContentView:view];
    [window setResizeIncrements:cell];
    [window setTitle:@"NeXTerm"];
    [window setDelegate:self];
    [window setFrameTopLeftPoint:NSMakePoint(80, screen.size.height - 60)];
    [window makeFirstResponder:view];
    return self;
}

- (void)dealloc
{
    [view detach];
    [session close];
    [window setDelegate:nil];
    [window release];
    [view release];
    [session release];
    [super dealloc];
}

- (NSWindow *)window { return window; }
- (NTSession *)session { return session; }
- (NTTermView *)view { return view; }

- (BOOL)start
{
    NSString *why = nil;
    if (![session start:&why]) {
        NSRunAlertPanel(@"NeXTerm", why, @"OK", nil, nil);
        return NO;
    }
    [window makeKeyAndOrderFront:nil];
    return YES;
}

/* ---------------------------------------------------------- session client */

- (void)sessionDidReceiveData:(NTSession *)s
{
    unsigned int ev = nt_take_events([s term]);
    if (ev & NT_EV_TITLE) {
        const char *t = nt_title([s term]);
        [window setTitle:t[0] ? utf8String(t) : @"NeXTerm"];
    }
    if (ev & NT_EV_BELL) NSBeep();
    if (ev & NT_EV_COLORS) nt_mark_all_dirty([s term]);
    [view scheduleFrame];
    if ([delegate respondsToSelector:@selector(windowController:sessionDataArrived:)])
        [delegate windowController:self sessionDataArrived:s];
}

- (void)sessionDidEnd:(NTSession *)s
{
    [view drawFrameNow];
    if ([delegate respondsToSelector:@selector(windowController:sessionEnded:)])
        [delegate windowController:self sessionEnded:s];
    if (!closing) [window performClose:nil];
}

/* ------------------------------------------------------------------ resize */

- (NSSize)windowWillResize:(NSWindow *)w toSize:(NSSize)frameSize
{
    NSSize cell = [NTTermView cellSize];
    NSRect f = NSMakeRect(0, 0, frameSize.width, frameSize.height);
    NSRect c = [NSWindow contentRectForFrameRect:f styleMask:STYLE];
    int cols = (int)(c.size.width / cell.width + 0.5), rows = (int)(c.size.height / cell.height + 0.5);

    if (cols < MIN_COLS) cols = MIN_COLS;
    if (rows < MIN_ROWS) rows = MIN_ROWS;
    c.size = NSMakeSize(cols * cell.width, rows * cell.height);
    return [NSWindow frameRectForContentRect:c styleMask:STYLE].size;
}

- (void)windowDidResize:(NSNotification *)n
{
    NSSize cell = [NTTermView cellSize], sz = [view frame].size;
    int cols = (int)(sz.width / cell.width), rows = (int)(sz.height / cell.height);
    nt_term *t = [session term];

    if (cols < 1 || rows < 1 || (cols == nt_cols(t) && rows == nt_rows(t))) return;
    [session resizeCols:cols rows:rows];
    [view setNeedsDisplay:YES];
    [window display];
}

- (void)setCols:(int)c rows:(int)r
{
    [window setContentSize:[view contentSizeForCols:c rows:r]];
    [self windowDidResize:nil];
}

/* ------------------------------------------------------------ focus, close */

- (void)windowDidBecomeKey:(NSNotification *)n { [view setFocused:YES]; }
- (void)windowDidResignKey:(NSNotification *)n { [view setFocused:NO]; }

- (BOOL)windowShouldClose:(id)sender
{
    closing = YES;
    [session hangup];
    return YES;
}

- (void)windowWillClose:(NSNotification *)n
{
    closing = YES;
    [session close];   /* the flush timer retains the session: stop it before this controller goes */
    [view detach];
    if ([delegate respondsToSelector:@selector(windowControllerDidClose:)])
        [delegate windowControllerDidClose:self];
}

@end

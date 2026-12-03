/*
 * fontenc - M1.0 probe. Draws bytes 0x80-0xFF in Courier with PSshow, two ways:
 *   left block:  [NSFont fontWithName:@"Courier" size:S] set, then PSshow
 *                (the path NeXTerm uses)
 *   right block: PSselectfont("Courier", S), then PSshow (the raw PostScript font)
 * Each block is 16 columns (low nibble) by 8 rows (0x8_ to 0xF_).
 * Compare the glyphs with the NeXTSTEP encoding chart.
 * Usage: fontenc [SIZE] [QUITFILE]
 * Build: cc -O -o fontenc fontenc.m -framework AppKit -framework Foundation
 */
#import <AppKit/AppKit.h>
#include <libc.h>
#include <stdio.h>

static float size = 18.0;
static const char *quitFile = "/tmp/quit-fontenc";

#define CELL 26.0
#define LEFT 40.0
#define TOP 40.0

@interface EncView : NSView
@end

@implementation EncView
- (void)block:(float)x0 raw:(BOOL)raw
{
    NSFont *f = [NSFont fontWithName:@"Courier" size:size];
    float h = [self bounds].size.height;
    char s[4];
    int r, c;

    [[NSColor blackColor] set];
    if (raw) PSselectfont("Courier", size); else [f set];
    for (c = 0; c < 16; c++) {
        sprintf(s, "%X", c);
        PSmoveto(x0 + c * CELL + 6, h - TOP + 6);
        PSshow(s);
    }
    for (r = 0; r < 8; r++) {
        sprintf(s, "%X", r + 8);
        PSmoveto(x0 - 26, h - TOP - (r + 1) * CELL + 6);
        PSshow(s);
        for (c = 0; c < 16; c++) {
            s[0] = (char)(0x80 + r * 16 + c);
            s[1] = 0;
            PSmoveto(x0 + c * CELL + 6, h - TOP - (r + 1) * CELL + 6);
            PSshow(s);
        }
    }
    [[NSColor lightGrayColor] set];
    for (r = 0; r <= 8; r++) PSrectfill(x0, h - TOP - r * CELL, 16 * CELL, 1);
    for (c = 0; c <= 16; c++) PSrectfill(x0 + c * CELL, h - TOP - 8 * CELL, 1, 8 * CELL);
}

- (void)drawRect:(NSRect)rect
{
    float h = [self bounds].size.height;
    [[NSColor whiteColor] set];
    NSRectFill([self bounds]);
    [[NSColor blackColor] set];
    [[NSFont fontWithName:@"Helvetica" size:12] set];
    PSmoveto(LEFT, h - 20);
    PSshow("A: NSFont Courier set + PSshow");
    PSmoveto(LEFT + 16 * CELL + 60, h - 20);
    PSshow("B: PSselectfont Courier + PSshow");
    [self block:LEFT raw:NO];
    [self block:LEFT + 16 * CELL + 60 raw:YES];
}
@end

@interface Ctl : NSObject
{
    NSWindow *win;
}
@end

@implementation Ctl
- (void)applicationDidFinishLaunching:(NSNotification *)n
{
    float w = LEFT * 2 + 32 * CELL + 60, hh = TOP + 9 * CELL + 10;
    win = [[NSWindow alloc] initWithContentRect:NSMakeRect(40, 300, w, hh)
        styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    [win setContentView:[[EncView alloc] initWithFrame:NSMakeRect(0, 0, w, hh)]];
    [win setTitle:@"fontenc"];
    [win makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [self performSelector:@selector(front:) withObject:nil afterDelay:1.0];
    [NSTimer scheduledTimerWithTimeInterval:0.5 target:self
        selector:@selector(tick:) userInfo:nil repeats:YES];
    fprintf(stderr, "fontenc: ready pid %d\n", getpid());
}
- (void)front:(id)x
{
    [win orderFrontRegardless];
    [win display];
}
- (void)tick:(NSTimer *)t
{
    if (access(quitFile, 0) == 0) {
        unlink(quitFile);
        [NSApp terminate:nil];
    }
}
@end

int main(int argc, char **argv)
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    if (argc > 1) size = atof(argv[1]);
    if (argc > 2) quitFile = argv[2];
    [NSApplication sharedApplication];
    [NSApp setDelegate:[[Ctl alloc] init]];
    [NSApp run];
    [pool release];
    return 0;
}

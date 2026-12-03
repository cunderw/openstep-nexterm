/*
 * keylog - M1.0 probe. One window with a view that logs every key event.
 * For each keyDown, keyUp, flagsChanged and performKeyEquivalent it writes one line:
 *   TYPE code=KEYCODE flags=HEX [ALT CTL CMD SHF NUM FN HELP] chars=HEX... ign=HEX...
 * Usage: keylog LOGFILE QUITFILE   (start it with nxlaunch as the desktop user)
 * Build: cc -O -o keylog keylog.m -framework AppKit -framework Foundation
 */
#import <AppKit/AppKit.h>
#include <libc.h>
#include <stdio.h>

static FILE *logf;
static const char *quitFile = "/tmp/quit-keylog";

static void hexs(NSString *s, char *out)
{
    int i, n = [s length];
    out[0] = 0;
    for (i = 0; i < n && i < 8; i++)
        sprintf(out + strlen(out), "%s%04X", i ? "," : "", (unsigned)[s characterAtIndex:i]);
    if (n == 0) strcpy(out, "-");
}

static void logEvent(const char *what, NSEvent *e)
{
    char c[80], ig[80];
    unsigned int f = [e modifierFlags];
    int type = [e type];

    if (type == NSKeyDown || type == NSKeyUp) {
        hexs([e characters], c);
        hexs([e charactersIgnoringModifiers], ig);
    } else {
        strcpy(c, "-");
        strcpy(ig, "-");
    }
    fprintf(logf, "%s code=%u flags=%08X [%s%s%s%s%s%s%s%s] chars=%s ign=%s\n",
        what, (unsigned)[e keyCode], f,
        (f & NSAlternateKeyMask) ? "ALT " : "",
        (f & NSControlKeyMask) ? "CTL " : "",
        (f & NSCommandKeyMask) ? "CMD " : "",
        (f & NSShiftKeyMask) ? "SHF " : "",
        (f & NSAlphaShiftKeyMask) ? "CAPS " : "",
        (f & NSNumericPadKeyMask) ? "NUM " : "",
        (f & NSFunctionKeyMask) ? "FN " : "",
        (f & NSHelpKeyMask) ? "HELP " : "",
        c, ig);
    fflush(logf);
}

@interface KeyView : NSView
@end

@implementation KeyView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)e { logEvent("down", e); }
- (void)keyUp:(NSEvent *)e { logEvent("up  ", e); }
- (void)flagsChanged:(NSEvent *)e { logEvent("flag", e); }
- (BOOL)performKeyEquivalent:(NSEvent *)e { logEvent("keq ", e); return YES; }
- (void)drawRect:(NSRect)r
{
    [[NSColor whiteColor] set];
    NSRectFill(r);
}
@end

@interface Ctl : NSObject
{
    NSWindow *win;
    KeyView *view;
}
@end

@implementation Ctl
- (void)applicationDidFinishLaunching:(NSNotification *)n
{
    win = [[NSWindow alloc] initWithContentRect:NSMakeRect(300, 400, 400, 200)
        styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
    view = [[KeyView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    [win setContentView:view];
    [win setTitle:@"keylog"];
    [win makeKeyAndOrderFront:nil];
    [win makeFirstResponder:view];
    [NSApp activateIgnoringOtherApps:YES];
    [self performSelector:@selector(front:) withObject:nil afterDelay:1.0];
    [NSTimer scheduledTimerWithTimeInterval:0.5 target:self
        selector:@selector(tick:) userInfo:nil repeats:YES];
    fprintf(logf, "ready pid %d\n", getpid());
    fflush(logf);
}
- (void)front:(id)x
{
    [NSApp activateIgnoringOtherApps:YES];
    [win orderFrontRegardless];
    [win makeKeyWindow];
    [win makeFirstResponder:view];
}
- (void)tick:(NSTimer *)t
{
    if (access(quitFile, 0) == 0) {
        unlink(quitFile);
        fprintf(logf, "quit\n");
        fflush(logf);   /* not fclose: events can still come before terminate: exits */
        [NSApp terminate:nil];
    }
}
@end

int main(int argc, char **argv)
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    logf = fopen(argc > 1 ? argv[1] : "/tmp/keylog.log", "w");
    if (logf == NULL) return 1;
    if (argc > 2) quitFile = argv[2];
    [NSApplication sharedApplication];
    [NSApp setDelegate:[[Ctl alloc] init]];
    [NSApp run];
    [pool release];
    return 0;
}

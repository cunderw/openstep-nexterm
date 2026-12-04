/*
 * NTAppDelegate.m: main menu (built in code, no nib), the first window,
 * and the test hook when NEXTERM_TEST is set.
 */
#import "NTAppDelegate.h"
#import "NTTestHook.h"
#import "NTFindPanel.h"
#import "NTAlert.h"
#include <stdlib.h>

#define START_COLS 80
#define START_ROWS 24
#define CASCADE 24.0   /* a new window: this much right of and below the key window */

@implementation NTAppDelegate

/*
 * Main menu: Shell, Edit (with the OPENSTEP Find submenu), Windows, Services, Hide, Quit.
 * The Shell and Windows actions have no target: they go along the responder chain (the
 * term view, the pane, the window, the window controller, NSApp, this delegate).
 * A Shift key equivalent is the shifted character (test/KEYS.txt, "M3 keys and ptys").
 * Copy, Paste and Select All go to the first responder (the term view, M2.5).
 * The Find items go to the shared NTFindPanel (M2.6).
 */
- (void)buildMenu
{
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"NeXTerm"];
    NSMenu *shell = [[NSMenu alloc] initWithTitle:@"Shell"];
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    NSMenu *find = [[NSMenu alloc] initWithTitle:@"Find"];
    NSMenu *windows = [[NSMenu alloc] initWithTitle:@"Windows"];
    NSMenu *services = [[NSMenu alloc] initWithTitle:@"Services"];
    NTFindPanel *fp = [NTFindPanel sharedPanel];
    NSArray *types = [NSArray arrayWithObject:NSStringPboardType];
    id item;

    [shell addItemWithTitle:@"New Window" action:@selector(newWindow:) keyEquivalent:@"n"];
    [shell addItemWithTitle:@"New Tab" action:@selector(newTab:) keyEquivalent:@"t"];
    [shell addItemWithTitle:@"Split Side by Side" action:@selector(splitVertically:) keyEquivalent:@"k"];
    [shell addItemWithTitle:@"Split Top and Bottom" action:@selector(splitHorizontally:) keyEquivalent:@"K"];
    [shell addItemWithTitle:@"Close" action:@selector(closeActive:) keyEquivalent:@"w"];
    item = [main addItemWithTitle:@"Shell" action:0 keyEquivalent:@""];
    [main setSubmenu:shell forItem:item];

    [find addItemWithTitle:@"Find Panel..." action:@selector(orderFrontFindPanel:) keyEquivalent:@"f"];
    [find addItemWithTitle:@"Find Next" action:@selector(findNext:) keyEquivalent:@"g"];
    [find addItemWithTitle:@"Find Previous" action:@selector(findPrevious:) keyEquivalent:@"d"];
    [find addItemWithTitle:@"Enter Selection" action:@selector(enterSelection:) keyEquivalent:@"e"];
    [find addItemWithTitle:@"Jump to Selection" action:@selector(jumpToSelection:) keyEquivalent:@"j"];
    {
        int i;
        for (i = 0; i < (int)[[find itemArray] count]; i++)
            [[[find itemArray] objectAtIndex:i] setTarget:fp];
    }
    [edit addItemWithTitle:@"Cut" action:0 keyEquivalent:@""];
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    item = [edit addItemWithTitle:@"Find" action:0 keyEquivalent:@""];
    [edit setSubmenu:find forItem:item];
    item = [main addItemWithTitle:@"Edit" action:0 keyEquivalent:@""];
    [main setSubmenu:edit forItem:item];

    [windows addItemWithTitle:@"Arrange in Front" action:@selector(arrangeInFront:) keyEquivalent:@""];
    [windows addItemWithTitle:@"Next Tab" action:@selector(selectNextTab:) keyEquivalent:@"}"];
    [windows addItemWithTitle:@"Previous Tab" action:@selector(selectPreviousTab:) keyEquivalent:@"{"];
    [windows addItemWithTitle:@"Next Pane" action:@selector(selectNextPane:) keyEquivalent:@"]"];
    [windows addItemWithTitle:@"Previous Pane" action:@selector(selectPreviousPane:) keyEquivalent:@"["];
    [windows addItemWithTitle:@"Miniaturize Window" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [windows addItemWithTitle:@"Close Window" action:@selector(performClose:) keyEquivalent:@"W"];
    item = [main addItemWithTitle:@"Windows" action:0 keyEquivalent:@""];
    [main setSubmenu:windows forItem:item];
    item = [main addItemWithTitle:@"Services" action:0 keyEquivalent:@""];
    [main setSubmenu:services forItem:item];
    [main addItemWithTitle:@"Hide" action:@selector(hide:) keyEquivalent:@"h"];
    [main addItemWithTitle:@"Quit" action:@selector(terminate:) keyEquivalent:@"q"];
    [NSApp setMainMenu:main];
    [NSApp setWindowsMenu:windows];
    [NSApp setServicesMenu:services];
    [NSApp registerServicesMenuSendTypes:types returnTypes:types];
}

- (void)applicationDidFinishLaunching:(NSNotification *)n
{
    NTWindowController *wc;
    const char *test = getenv("NEXTERM_TEST");

    controllers = [[NSMutableArray alloc] init];
    /*
     * AppKit 4.2 bug (tools/secondinstance.sh): each new NSMenu makes a prototype NSMenuCell
     * with the user-key flag and releases it. -[NSButtonCell dealloc] then calls
     * setKeyEquivalent:@"", and when no live cell holds "" the DYING cell enters the key
     * equivalent table. A later prototype at the same address is released twice:
     * "FREED(id): message _setControlView:" at launch, in some heap layouts only.
     * A live cell that holds "" before the first NSMenu keeps the dying cells out. It needs
     * the user-key flag, as the prototypes have it. It is never released.
     */
    {
        id keeper = [[NSClassFromString(@"NSMenuCell") alloc] init];
        [keeper performSelector:@selector(_useUserKeyEquivalent)];
        [keeper setKeyEquivalent:@""];
    }
    [self buildMenu];
    wc = [[NTWindowController alloc] initWithCols:START_COLS rows:START_ROWS delegate:self];
    if (!wc || ![wc start]) {
        [NSApp terminate:nil];
        return;
    }
    [controllers addObject:wc];
    [wc release];
    /* A launch from the Workspace or "open" does not make the window key without this. */
    [NSApp activateIgnoringOtherApps:YES];
    [[wc window] makeKeyAndOrderFront:nil];
    if (test && test[0]) {
        hook = [[NTTestHook alloc] initWithFile:test controller:wc];
        [hook begin];
    }
}

- (NSArray *)controllers { return controllers; }

/* The window to cascade a new window from: the key window when it is one of ours, else the
   main window, else the newest window. nil with no window. */
- (NSWindow *)cascadeBase
{
    NSWindow *w;
    int i;
    for (i = 0; i < 2; i++) {
        w = i == 0 ? [NSApp keyWindow] : [NSApp mainWindow];
        if (w && [[w delegate] isKindOfClass:[NTWindowController class]] &&
            [controllers indexOfObjectIdenticalTo:[w delegate]] != NSNotFound)
            return w;
    }
    return [controllers count] ? [[controllers lastObject] window] : nil;
}

/* Shell > New Window (Command-n): an 80x24 window with one tab, cascaded from the key
   window. A window that would leave the screen goes to the first window's place. */
- (void)newWindow:(id)sender
{
    NTWindowController *wc;
    NSWindow *base = [self cascadeBase];
    NSRect s = [[NSScreen mainScreen] frame], f;

    wc = [[NTWindowController alloc] initWithCols:START_COLS rows:START_ROWS delegate:self];
    if (!wc) { NSBeep(); return; }
    if (base) {
        NSRect b = [base frame];
        f = [[wc window] frame];
        f.origin.x = b.origin.x + CASCADE;
        f.origin.y = NSMaxY(b) - CASCADE - f.size.height;
        if (f.origin.y >= 0 && NSMaxX(f) <= s.size.width) [[wc window] setFrameTopLeftPoint:NSMakePoint(f.origin.x, NSMaxY(f))];
    }
    if (![wc start]) {   /* no free pty: an alert told the user */
        [wc release];
        return;
    }
    [controllers addObject:wc];
    [wc release];
}

- (void)windowController:(NTWindowController *)wc sessionDataArrived:(NTSession *)s
{
    [hook sessionData];
}

- (void)windowController:(NTWindowController *)wc sessionEnded:(NTSession *)s
{
    [hook sessionEnded];
}

- (void)windowController:(NTWindowController *)wc closedPid:(int)pid fd:(int)fd
{
    [hook shellClosedPid:pid fd:fd];
}

- (void)windowControllerDidClose:(NTWindowController *)wc
{
    [[wc retain] autorelease];
    [controllers removeObjectIdenticalTo:wc];
    [hook windowClosed:wc];
    if ([controllers count] == 0 && ![hook keepsAppAlive])
        [NSApp performSelector:@selector(terminate:) withObject:nil afterDelay:0.5];
}

/* Quit (Command-q) asks when a pane of any window runs a program. The hook's own quit
   (quit, hook.quit, a failure) does not ask. */
- (BOOL)applicationShouldTerminate:(NSApplication *)sender
{
    int i, n = 0;

    if ([hook skipsQuitConfirm]) return YES;
    for (i = 0; i < (int)[controllers count]; i++) n += [[controllers objectAtIndex:i] runningPaneCount];
    if (n == 0) return YES;
    return [NTAlert confirmPanes:n question:@"Quit NeXTerm?" button:@"Quit"];
}

- (void)applicationWillTerminate:(NSNotification *)n
{
    int i;
    for (i = 0; i < (int)[controllers count]; i++)
        [[controllers objectAtIndex:i] hangupAll];
}

@end

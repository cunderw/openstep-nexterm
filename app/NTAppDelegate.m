/*
 * NTAppDelegate.m: main menu (built in code, no nib), the first window,
 * and the test hook when NEXTERM_TEST is set.
 */
#import "NTAppDelegate.h"
#import "NTTestHook.h"
#import "NTFindPanel.h"
#import "NTAlert.h"
#import "NTProfile.h"
#import "NTPrefsPanel.h"
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

#define CASCADE 24.0   /* a new window: this much right of and below the key window */
#define APP_VERSION @"Version 1.0"
#define INFO_W 400.0
#define INFO_H 120.0

/* YES when the first verb (the first line that is not blank or a # comment) of the test
   command file is prefs-keep (NTTestHookPrefs.m). */
static BOOL firstVerbIsPrefsKeep(const char *file)
{
    FILE *f = fopen(file, "r");
    char buf[4096], *p;   /* the hook reads lines of the same size */
    BOOL keep = NO;

    if (!f) return NO;
    while (fgets(buf, sizeof(buf), f)) {
        for (p = buf; *p == ' ' || *p == '\t'; p++) ;
        if (*p == '#' || *p == '\n' || *p == '\r' || !*p) continue;
        keep = strncmp(p, "prefs-keep", 10) == 0 && (p[10] == 0 || p[10] == ' ' || p[10] == '\n' || p[10] == '\r');
        break;
    }
    fclose(f);
    return keep;
}

@interface NTAppDelegate (Private)
- (void)rebuildProfileMenu:(NSNotification *)n;
@end

@implementation NTAppDelegate

/*
 * Main menu: Info (Info Panel..., Preferences..., M4.2), Shell (with New Tab with Profile, M4.2), Edit (with
 * the OPENSTEP Find submenu), Windows, Services, Hide, Quit.
 * The Shell and Windows actions have no target: they go along the responder chain (the
 * term view, the pane, the window, the window controller, NSApp, this delegate).
 * A Shift key equivalent is the shifted character (test/KEYS.txt, "M3 keys and ptys").
 * Copy, Paste and Select All go to the first responder (the term view, M2.5).
 * The Find items go to the shared NTFindPanel (M2.6).
 */
- (void)buildMenu
{
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"NeXTerm"];
    NSMenu *info = [[NSMenu alloc] initWithTitle:@"Info"];
    NSMenu *shell = [[NSMenu alloc] initWithTitle:@"Shell"];
    NSMenu *withProfile = [[NSMenu alloc] initWithTitle:@"New Tab with Profile"];
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    NSMenu *find = [[NSMenu alloc] initWithTitle:@"Find"];
    NSMenu *windows = [[NSMenu alloc] initWithTitle:@"Windows"];
    NSMenu *services = [[NSMenu alloc] initWithTitle:@"Services"];
    NTFindPanel *fp = [NTFindPanel sharedPanel];
    NSArray *types = [NSArray arrayWithObject:NSStringPboardType];
    id item;

    item = [info addItemWithTitle:@"Info Panel..." action:@selector(orderFrontInfoPanel:) keyEquivalent:@""];
    [item setTarget:self];
    /* Command-, is free (test/KEYS.txt: alt-comma arrives as Command 002C). */
    item = [info addItemWithTitle:@"Preferences..." action:@selector(orderFrontPreferences:) keyEquivalent:@","];
    [item setTarget:self];
    item = [main addItemWithTitle:@"Info" action:0 keyEquivalent:@""];
    [main setSubmenu:info forItem:item];

    [shell addItemWithTitle:@"New Window" action:@selector(newWindow:) keyEquivalent:@"n"];
    [shell addItemWithTitle:@"New Tab" action:@selector(newTab:) keyEquivalent:@"t"];
    /* One item for each profile (-rebuildProfileMenu: on a change). The action goes to the
       key window's controller; the item title is the profile name. */
    profileMenu = withProfile;
    [self rebuildProfileMenu:nil];
    item = [shell addItemWithTitle:@"New Tab with Profile" action:0 keyEquivalent:@""];
    [shell setSubmenu:withProfile forItem:item];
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

/* New Tab with Profile: one item for each profile, in store order. n: a profile change, or
   nil at launch. Only a change of the profile list rebuilds it. */
- (void)rebuildProfileMenu:(NSNotification *)n
{
    NSString *c = n ? [[n userInfo] objectForKey:@"Change"] : nil;
    NSArray *names = [[NTProfileStore sharedStore] profileNames], *items;
    int i;

    if (c && !([c isEqualToString:@"new"] || [c isEqualToString:@"rename"] || [c isEqualToString:@"delete"] ||
               [c isEqualToString:@"reset"] || [c isEqualToString:@"reload"]))
        return;
    items = [NSArray arrayWithArray:[profileMenu itemArray]];
    for (i = 0; i < (int)[items count]; i++) [profileMenu removeItem:[items objectAtIndex:i]];
    for (i = 0; i < (int)[names count]; i++)
        [profileMenu addItemWithTitle:[names objectAtIndex:i] action:@selector(newTabWithProfile:) keyEquivalent:@""];
    [profileMenu sizeToFit];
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
    /* Test mode: a profile left by one test must not shape the next test's first window. */
    if (test && test[0] && !firstVerbIsPrefsKeep(test)) [NTProfileStore clearDomain];
    [NTProfileStore sharedStore];   /* loads the profiles and the themes */
    [self buildMenu];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(rebuildProfileMenu:)
        name:NTProfileDidChangeNotification object:nil];
    wc = [[NTWindowController alloc] initWithCols:[[[NTProfileStore sharedStore] defaultProfile] columns]
        rows:[[[NTProfileStore sharedStore] defaultProfile] rows] delegate:self];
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

/* A label of the Info panel: no border, no background, not editable. */
static void infoLabel(NSView *v, NSRect r, NSString *s, NSFont *f)
{
    NSTextField *t = [[NSTextField alloc] initWithFrame:r];
    [t setStringValue:s];
    [t setFont:f];
    [t setEditable:NO];
    [t setSelectable:NO];
    [t setBordered:NO];
    [t setBezeled:NO];
    [t setDrawsBackground:NO];
    [v addSubview:t];
    [t release];
}

/* The Info panel in the 4.2 style: the app icon at the left, the name in large bold type,
   the version and a one-line description below it. */
- (NSPanel *)infoPanel
{
    NSImageView *icon;
    NSView *cv;

    if (infoPanel) return infoPanel;
    infoPanel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, INFO_W, INFO_H)
        styleMask:NSTitledWindowMask | NSClosableWindowMask backing:NSBackingStoreBuffered defer:YES];
    [infoPanel setTitle:@"Info"];
    [infoPanel setReleasedWhenClosed:NO];
    [infoPanel setDelegate:self];
    cv = [infoPanel contentView];
    icon = [[NSImageView alloc] initWithFrame:NSMakeRect(16, INFO_H - 16 - 48, 48, 48)];
    [icon setImage:[NSApp applicationIconImage]];
    [icon setEditable:NO];
    [cv addSubview:icon];
    [icon release];
    infoLabel(cv, NSMakeRect(80, INFO_H - 50, INFO_W - 96, 32), @"NeXTerm", [NSFont boldSystemFontOfSize:24]);
    infoLabel(cv, NSMakeRect(80, INFO_H - 72, INFO_W - 96, 18), APP_VERSION, [NSFont systemFontOfSize:12]);
    infoLabel(cv, NSMakeRect(16, 16, INFO_W - 32, 18), @"A terminal for OPENSTEP 4.2: tabs, split panes, 256 colours.",
        [NSFont systemFontOfSize:12]);
    [infoPanel center];
    return infoPanel;
}

/* Info > Info Panel... */
- (void)orderFrontInfoPanel:(id)sender
{
    [[self infoPanel] makeKeyAndOrderFront:sender];
}

- (void)closeActive:(id)sender
{
    if (infoPanel && [infoPanel isKeyWindow]) [infoPanel performClose:sender];
}

/* Close reaches this object only when no window controller takes it: enable it only for the
   key Info panel, so Close stays disabled when no terminal window and no panel is key. */
- (BOOL)validateMenuItem:(id <NSMenuItem>)item
{
    if ([item action] == @selector(closeActive:)) return infoPanel && [infoPanel isKeyWindow];
    return YES;
}

/* Info > Preferences... (Command-,). */
- (void)orderFrontPreferences:(id)sender
{
    [[NTPrefsPanel sharedPanel] show];
}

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

/* Shell > New Window (Command-n): a window of the default profile's Columns x Rows with one
   tab, cascaded from the key window. A window that would leave the screen goes to the first
   window's place. */
- (void)newWindow:(id)sender
{
    NTWindowController *wc;
    NSWindow *base = [self cascadeBase];
    NSRect s = [[NSScreen mainScreen] frame], f;

    wc = [[NTWindowController alloc] initWithCols:[[[NTProfileStore sharedStore] defaultProfile] columns]
        rows:[[[NTProfileStore sharedStore] defaultProfile] rows] delegate:self];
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

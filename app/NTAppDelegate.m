/*
 * NTAppDelegate.m: main menu (built in code, no nib), the first window,
 * and the test hook when NEXTERM_TEST is set.
 */
#import "NTAppDelegate.h"
#import "NTTestHook.h"
#import "NTFindPanel.h"
#include <stdlib.h>

#define START_COLS 80
#define START_ROWS 24

@implementation NTAppDelegate

/*
 * Main menu: Edit (with the OPENSTEP Find submenu), Windows, Services, Hide, Quit.
 * Copy, Paste and Select All go to the first responder (the term view, M2.5).
 * The Find items go to the shared NTFindPanel (M2.6).
 */
- (void)buildMenu
{
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"NeXTerm"];
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    NSMenu *find = [[NSMenu alloc] initWithTitle:@"Find"];
    NSMenu *windows = [[NSMenu alloc] initWithTitle:@"Windows"];
    NSMenu *services = [[NSMenu alloc] initWithTitle:@"Services"];
    NTFindPanel *fp = [NTFindPanel sharedPanel];
    NSArray *types = [NSArray arrayWithObject:NSStringPboardType];
    id item;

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
    [windows addItemWithTitle:@"Miniaturize Window" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [windows addItemWithTitle:@"Close Window" action:@selector(performClose:) keyEquivalent:@"w"];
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

- (void)windowController:(NTWindowController *)wc sessionDataArrived:(NTSession *)s
{
    [hook sessionData];
}

- (void)windowController:(NTWindowController *)wc sessionEnded:(NTSession *)s
{
    [hook sessionEnded];
}

- (void)windowControllerDidClose:(NTWindowController *)wc
{
    [[wc retain] autorelease];
    [controllers removeObject:wc];
    if ([controllers count] == 0 && ![hook keepsAppAlive])
        [NSApp performSelector:@selector(terminate:) withObject:nil afterDelay:0.5];
}

- (void)applicationWillTerminate:(NSNotification *)n
{
    int i;
    for (i = 0; i < (int)[controllers count]; i++)
        [[[controllers objectAtIndex:i] session] hangup];
}

@end

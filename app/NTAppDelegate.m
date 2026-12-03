/*
 * NTAppDelegate.m: main menu (built in code, no nib), the first window,
 * and the test hook when NEXTERM_TEST is set.
 */
#import "NTAppDelegate.h"
#import "NTTestHook.h"
#include <stdlib.h>

#define START_COLS 80
#define START_ROWS 24

@implementation NTAppDelegate

- (void)buildMenu
{
    NSMenu *main = [[NSMenu alloc] initWithTitle:@"NeXTerm"];
    NSMenu *windows = [[NSMenu alloc] initWithTitle:@"Windows"];
    NSMenu *services = [[NSMenu alloc] initWithTitle:@"Services"];
    id item;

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

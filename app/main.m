/*
 * main.m: NeXTerm.app. No nib: the delegate builds the menu and the window.
 * Arguments are ignored. Workspace starts the app as "NeXTerm -MachLaunch N N".
 */
#import <AppKit/AppKit.h>
#import "NTAppDelegate.h"

int main(int argc, char **argv)
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    [NSApplication sharedApplication];
    [NSApp setDelegate:[[NTAppDelegate alloc] init]];
    [NSApp run];
    [pool release];
    return 0;
}

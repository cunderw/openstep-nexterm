/*
 * NTAppDelegate: main menu, the windows (window controllers), and the test hook.
 * At launch: the menu keeper cell, then in test mode the NeXTermTest domain is removed
 * (unless the first verb is prefs-keep), then the profile store loads (NTProfile.h), then
 * the menu, then the first window with the default profile.
 */
#import <AppKit/AppKit.h>
#import "NTWindowController.h"

@class NTTestHook;

@interface NTAppDelegate : NSObject
{
    NSMutableArray *controllers;   /* retained: one NTWindowController for each window */
    NTTestHook *hook;
}
/* The window controllers, in creation order. */
- (NSArray *)controllers;
/* Shell menu: New Window (Command-n): 80x24, cascaded from the key window; it becomes key. */
- (void)newWindow:(id)sender;
/* Info menu: Preferences... (Command-,): the shared NTPrefsPanel (M4.4; M4.2 beeps). */
- (void)orderFrontPreferences:(id)sender;
@end

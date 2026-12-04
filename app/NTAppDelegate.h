/*
 * NTAppDelegate: main menu, the windows (window controllers), and the test hook.
 * At launch: the menu keeper cell, then in test mode the NeXTermTest domain is removed
 * (unless the first verb is prefs-keep), then the profile store loads (NTProfile.h), then
 * the menu, then the first window with the default profile (its Columns x Rows).
 * New Tab with Profile has one item for each profile; the delegate rebuilds it when a profile
 * is made, renamed or deleted, and at a reset or reload of the store (M4.3).
 */
#import <AppKit/AppKit.h>
#import "NTWindowController.h"

@class NTTestHook;

@interface NTAppDelegate : NSObject
{
    NSMutableArray *controllers;   /* retained: one NTWindowController for each window */
    NTTestHook *hook;
    NSPanel *infoPanel;            /* retained; made at the first Info Panel... */
    NSMenu *profileMenu;           /* Shell > New Tab with Profile (the main menu retains it) */
}
/* The window controllers, in creation order. */
- (NSArray *)controllers;
/* Shell menu: New Window (Command-n): the default profile's Columns x Rows (M4.3), cascaded
   from the key window; it becomes key. */
- (void)newWindow:(id)sender;
/* Info menu: Info Panel... (no key): the app's name, version and a one-line description. */
- (void)orderFrontInfoPanel:(id)sender;
- (NSPanel *)infoPanel;          /* made at the first call */
/* Info menu: Preferences... (Command-,): the shared NTPrefsPanel (M4.4; M4.2 beeps). */
- (void)orderFrontPreferences:(id)sender;
/* Command-w while the Info panel is key: the panel's delegate (this object) comes before the
   main window in the responder chain, so the panel closes and no pane does. */
- (void)closeActive:(id)sender;
@end

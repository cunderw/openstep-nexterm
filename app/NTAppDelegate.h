/*
 * NTAppDelegate: main menu and the windows (window controllers).
 * At launch: the menu keeper cell, then the profile store loads (NTProfile.h), then
 * the menu, then the first window with the default profile (its Columns x Rows).
 * New Tab with Profile has one item for each profile; the delegate rebuilds it when a profile
 * is made, renamed or deleted (M4.3).
 */
#import <AppKit/AppKit.h>
#import "NTWindowController.h"

@interface NTAppDelegate : NSObject
{
    NSMutableArray *controllers;   /* retained: one NTWindowController for each window */
    NSPanel *infoPanel;            /* retained; made at the first Info Panel... */
    NSMenu *profileMenu;           /* Shell > New Tab with Profile (the main menu retains it) */
}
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

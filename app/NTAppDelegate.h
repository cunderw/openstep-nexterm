/*
 * NTAppDelegate: main menu, the windows (window controllers), and the test hook.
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
@end

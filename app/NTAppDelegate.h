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
/* Shell menu: New Window (Command-n). M3.1 writes the body. */
- (void)newWindow:(id)sender;
@end

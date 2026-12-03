/*
 * NTAppDelegate: main menu, the first window, and the test hook.
 */
#import <AppKit/AppKit.h>
#import "NTWindowController.h"

@class NTTestHook;

@interface NTAppDelegate : NSObject
{
    NSMutableArray *controllers;
    NTTestHook *hook;
}
@end

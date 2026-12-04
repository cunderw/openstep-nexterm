/*
 * NTTabBar: the tab bar at the top of a window with two or more tabs (M3.1).
 * Drawn in code (the guest AppKit has no NSTabView). M3.1 owns this file and NTTabBar.m.
 * M3.0: an empty view class, never shown.
 */
#import <AppKit/AppKit.h>

@interface NTTabBar : NSView
{
}
/* The bar height in pixels. The window grows by it when the bar appears. */
+ (float)barHeight;
@end

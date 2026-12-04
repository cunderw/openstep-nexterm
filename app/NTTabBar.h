/*
 * NTTabBar: the tab bar at the top of a window with two or more tabs (M3.1).
 * Drawn in code (the guest AppKit has no NSTabView). M3.1 owns this file and NTTabBar.m.
 *
 * Each tab has equal width: a close box at the left, the label, and an activity mark at the
 * right (output or a bell in a tab that is not the active tab). The active tab has the
 * background of its active pane and no bottom edge, so it joins the content below it.
 *
 * The bar reads the tabs from its target (the window controller: -tabCount,
 * -activeTabIndex, -treeAtIndex:). A click (mouse down and up on the same tab, or on the
 * same close box) sets -clickedTab and -clickedClose and sends -tabBarClicked: to the
 * target. There is no modal loop and no drag. The bar never becomes the first responder.
 */
#import <AppKit/AppKit.h>

@interface NTTabBar : NSView
{
    id target;          /* not retained: the window controller */
    int downTab;        /* the tab under the mouse down, -1 when none */
    BOOL downClose;     /* the mouse down was in that tab's close box */
    int clickedTab;
    BOOL clickedClose;
}
/* The bar height in pixels. The window grows by it when the bar appears. */
+ (float)barHeight;
- (void)setTarget:(id)t;
/* The tab and the part of the last click. */
- (int)clickedTab;
- (BOOL)clickedClose;
/* Tab i and its close box, in bar coordinates. */
- (NSRect)rectOfTab:(int)i;
- (NSRect)closeRectOfTab:(int)i;
/* The tab at p (bar coordinates), -1 when none; *inClose: p is in its close box. */
- (int)tabAtPoint:(NSPoint)p close:(BOOL *)inClose;
@end

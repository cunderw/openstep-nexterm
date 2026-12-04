/*
 * NTPaneTree: the panes of one tab. Its root view is one NTPane, or an NSSplitView (NTSplit)
 * with exactly two children, each an NTPane or another such split. Every split makes a new
 * binary split around one pane: the old pane is the first child, the new pane the second.
 * A split with a vertical divider (side by side) is "V(a,b)" in the layout dump, a split
 * with a horizontal divider (stacked) is "H(a,b)". NSSplitView is flipped: the first child
 * of an H split is the top one.
 *
 * Sizes. The tree is the delegate of each split. The first child of a split takes whole
 * cells (its fixed pixels, such as scrollers and inner dividers, plus k cells); the second
 * child takes the rest of the pixels. Each split keeps the fraction of its first child.
 * A window resize applies the fraction again and snaps (splitView:resizeSubviewsWithOldSize:).
 * A divider drag is NSSplitView's own modal loop; at the mouse up the split posts
 * did-resize, and the tree snaps the new position and keeps it as the fraction.
 * Every child stays at NT_MIN_COLS x NT_MIN_ROWS or more: each layout (split, window resize,
 * the snap after a drag) clamps the first child to both minimum sizes. The constrain delegate
 * method also limits a drag in progress (not tested; the clamp alone holds the minimum).
 *
 * Ownership: the tree retains its root view and its panes (tree order). The owner (the
 * window controller) is not retained. A hidden tab keeps its root view here; the root view
 * is not in the window then. The splits do not retain their delegate (the tree): -teardown
 * and a collapse set it to nil.
 */
#import <AppKit/AppKit.h>
#import "NTPane.h"
#import "NTWindowController.h"

@interface NTPaneTree : NSObject
{
    id owner;                    /* not retained: the window controller */
    NSView *rootView;            /* retained: an NTPane or an NSSplitView; nil when empty */
    NSMutableArray *panes;       /* retained: the NTPane objects in tree order */
    NTPane *activePane;          /* one of panes */
    NSRect frame;                /* the tab area in the window content view */
    BOOL activity;               /* output or a bell while the tab was hidden (M3.1) */
}
- (id)initWithPane:(NTPane *)p owner:(id)o;
- (NSView *)rootView;
- (NTPane *)activePane;
- (void)setActivePane:(NTPane *)p;
- (int)paneCount;
- (NTPane *)paneAtIndex:(int)i;           /* tree order */
- (NTPane *)paneWithId:(int)n;            /* nil when no pane of this tree has id n */
- (BOOL)containsPane:(NTPane *)p;
/* The tab area: the root view takes it (also when the tab is hidden). */
- (void)setFrame:(NSRect)f;
- (NSRect)frame;
/* The smallest root size that keeps every pane at NT_MIN_COLS x NT_MIN_ROWS or more. */
- (NSSize)minSize;
/* Drop pane p from the tree (the caller has torn it down). The other child of its split
   takes the split's frame and place. When p was the active pane, the first pane (tree
   order) of that other child becomes active. The last pane leaves the tree empty: rootView
   nil, and the old root view out of its superview. The caller sets the first responder. */
- (void)removePane:(NTPane *)p;
/* Split pane p: vertical YES gives side by side. The new pane (a new session from the
   owner's -makePaneWithFrame:profile: with the default profile, owner question 4) is the
   second child and the active pane. A split snaps its first child to that child's cells. nil: with a beep
   when p is smaller than two minimum panes and a divider in that direction, with an alert
   (NTAlert) when no pty is free. The caller sets the first responder. */
- (NTPane *)splitPane:(NTPane *)p vertical:(BOOL)v;
/* Put the divider of the split whose first child is p at fraction f (0..1) of the room, as
   a divider drag would (snapped to whole cells, within the minimum sizes). NO when p is not
   the first child of a split. */
- (BOOL)setDividerOfPane:(NTPane *)p fraction:(float)f;
/* The "tree" and "pane" lines of the layout dump (NTTestHook.h) for tab number tab. */
- (void)appendLayout:(NSMutableData *)d tab:(int)tab;
/* Tear down every pane and forget every split delegate. Idempotent. */
- (void)teardown;
/* The OSC title of the active pane (UTF-8, may be empty), and the tab label. */
- (const char *)title;
- (const char *)label;
- (BOOL)activity;
- (void)setActivity:(BOOL)a;
@end

/* Layout dump text (bytes, UTF-8): printf to d, and a string in quotes (" and \ escaped). */
void NTLayoutPrintf(NSMutableData *d, const char *fmt, ...);
void NTLayoutQuoted(NSMutableData *d, const char *s);

/*
 * The pane actions of the window controller (the Shell and Windows menus). Bodies in
 * NTPaneTree.m. They act on the active pane of the active tab. A split of a pane that is too
 * small beeps (no free pty: an alert); so does a pane move with one pane.
 */
@interface NTWindowController (Panes)
- (void)splitVertically:(id)sender;      /* Command-k: panes side by side */
- (void)splitHorizontally:(id)sender;    /* Command-K: panes on top of each other */
- (void)selectNextPane:(id)sender;       /* Command-] */
- (void)selectPreviousPane:(id)sender;   /* Command-[ */
- (BOOL)validatePaneMenuItem:(id)item;
@end

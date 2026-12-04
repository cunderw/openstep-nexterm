/*
 * NTPaneTree: the panes of one tab. Its root view is one NTPane, or (M3.2) an NSSplitView
 * with exactly two children, each an NTPane or another such split.
 *
 * M3.0 holds the API with one-pane bodies. M3.2 owns this file and NTPaneTree.m:
 * splits, collapse on close, tree order, the split delegate, minSize, and the layout lines.
 *
 * Ownership: the tree retains its root view and its panes (tree order). The owner (the
 * window controller) is not retained. A hidden tab keeps its root view here; the root view
 * is not in the window then.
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
/* Drop pane p from the tree (the caller has torn it down). The last pane leaves the tree
   empty: rootView nil, and the old root view out of its superview. */
- (void)removePane:(NTPane *)p;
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
 * NTPaneTree.m: M3.0 stubs that beep, M3.2 the splits and the pane moves.
 */
@interface NTWindowController (Panes)
- (void)splitVertically:(id)sender;      /* Command-k: panes side by side */
- (void)splitHorizontally:(id)sender;    /* Command-K: panes on top of each other */
- (void)selectNextPane:(id)sender;       /* Command-] */
- (void)selectPreviousPane:(id)sender;   /* Command-[ */
- (BOOL)validatePaneMenuItem:(id)item;
@end

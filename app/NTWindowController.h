/*
 * NTWindowController: one terminal window. It holds tabs; each tab is an NTPaneTree of
 * panes; each pane (NTPane) holds one session and its view.
 *
 * -view and -session return the ACTIVE pane of the ACTIVE tab, so every M1/M2 caller
 * (the test hook, the Find panel) works on that pane unchanged.
 *
 * Window content: the tab bar at the top when the window has two or more tabs (M3.1),
 * and the tab area below it. The active tab's root view fills the tab area.
 */
#import <AppKit/AppKit.h>
#import "NTSession.h"
#import "NTTermView.h"

@class NTPane, NTPaneTree, NTTabBar;

@interface NTWindowController : NSObject
{
    NSWindow *window;            /* retained, releasedWhenClosed NO */
    NSMutableArray *tabs;        /* retained: NTPaneTree, one for each tab */
    int activeTab;               /* index in tabs */
    NTTabBar *tabBar;            /* retained; in the window only with two or more tabs (M3.1) */
    int lastPaneId;              /* pane ids P1, P2, ... for this window */
    id delegate;                 /* not retained: the app delegate (NTWindowControllerDelegate) */
    BOOL closing;
    BOOL confirmed;              /* a confirm said yes: windowShouldClose: does not ask again */
    double quietUntil;           /* NTNow time: until then output in a hidden tab sets no mark */
    int beeps, flashes;          /* bells of this window's panes: NSBeep() calls and visual bells shown (M4.3) */
}
- (id)initWithCols:(int)c rows:(int)r delegate:(id)d;
/* Starts the shell and shows the window. NO when no pty is free (an alert told the user). */
- (BOOL)start;
- (NSWindow *)window;
- (NTSession *)session;          /* the active pane's */
- (NTTermView *)view;            /* the active pane's */
- (NTPane *)activePane;
- (NTPaneTree *)activeTree;
- (int)tabCount;
- (int)activeTabIndex;
- (NTPaneTree *)treeAtIndex:(int)i;
- (NTPane *)paneWithId:(int)n;   /* in any tab of this window; nil when none */
/* The window content size for one pane of c x r cells: the pane, plus the bar when shown.
   The cells are the active pane's (the default profile's before the first pane exists). */
- (NSSize)contentSizeForCols:(int)c rows:(int)r;
/* Resize the window to one pane of c x r cells (the same path as a user resize). */
- (void)setCols:(int)c rows:(int)r;
/* A started pane with the next id, frame f and profile name (NTProfile.h), or nil when no
   pty is free (an alert tells the user why; NTAlert). New tabs (M3.1) and splits (M3.2)
   call it. -makePaneWithFrame: takes the default profile. */
- (NTPane *)makePaneWithFrame:(NSRect)f profile:(NSString *)name;
- (NTPane *)makePaneWithFrame:(NSRect)f;
/* Close pane p now: report its shell, tear it down, drop it from its tab; an empty tab
   closes, and the last pane of the window closes the window. */
- (void)removePane:(NTPane *)p;
/* The "window" line, then each tab's "tab", "tree" and "pane" lines (NTTestHook.h). */
- (void)appendLayout:(NSMutableData *)d windowIndex:(int)i;
/* SIGHUP to the shell of every pane in every tab (the app quits). */
- (void)hangupAll;
/* The panes of every tab that run a program (-[NTSession hasRunningJob]): the quit confirm. */
- (int)runningPaneCount;

/* Pane notices (NTPane.h). */
- (void)pane:(NTPane *)p events:(unsigned int)ev;
- (void)paneEnded:(NTPane *)p;
- (void)paneBecameActive:(NTPane *)p;

/*
 * Closing (M3.3). Each user close asks first (NTAlert) when a pane that it closes runs a
 * program: Close (the active pane), Close Tab (the tab close box), Close Window (Command-W,
 * the close box: windowShouldClose:). A close of the last pane or the last tab is a window
 * close, so it asks once, in windowShouldClose:. A shell that exits never asks.
 */
/* Shell menu: Close (Command-w): the active pane, then its tab, then the window. */
- (void)closeActive:(id)sender;

/* Tabs (M3.1 writes the bodies; M3.0 has one tab). */
- (void)newTab:(id)sender;                 /* Command-t */
- (void)selectNextTab:(id)sender;          /* Command-} */
- (void)selectPreviousTab:(id)sender;      /* Command-{ */
- (void)selectTabAtIndex:(int)i;
- (void)closeTab:(id)sender;               /* the tab close box; sender: the tab bar */
- (void)tabBarClicked:(id)sender;          /* the tab bar's action */

/*
 * Profiles (M4.3). The controller observes NTProfileDidChangeNotification (NTProfile.h) while
 * it lives, and applies a change to every pane of every tab whose profile it names
 * (-[NTPane applyProfileKeys:]): "set" applies its Keys; "rename" renames the panes; "delete"
 * moves the panes of a deleted profile to the default profile and applies every key; "reset"
 * and "reload" do that for panes whose profile is gone and apply every key to every pane.
 * A cell change: a one-pane active tab keeps cols x rows and the window resizes (keeping its
 * top-left corner, clamped to the screen, where it floors to fewer cells); a pane in a split or
 * in a hidden tab keeps its pixels and floors to its new cell. Only panes whose cols or rows
 * change get SIGWINCH. The resize increments follow the active pane's cell.
 */
- (void)profileDidChange:(NSNotification *)n;
- (void)newTabWithProfile:(id)sender;           /* Shell > New Tab with Profile; the item title
                                                   is the profile name */
/* A new tab whose pane takes profile name (New Tab: the default profile). NO when no tab was
   made (no free pty: an alert told the user). */
- (BOOL)newTabWithProfileNamed:(NSString *)name;
/* Resize the window to one pane of c x r cells of the active pane: the top-left corner stays,
   and the window stays on the screen (fewer cells when it does not fit). It does not go below
   the minSize of any tab (more cells then). A new window clamps Columns x Rows the same way. */
- (void)fitCols:(int)c rows:(int)r;
/* The bell mode of pane p: its profile's Bell (beep, flash or none), read at each bell. */
- (NSString *)bellModeOfPane:(NTPane *)p;
/* The bells that this window gave so far (the test hook's expect-bells). */
- (int)beepCount;
- (int)flashCount;
@end

@interface NSObject (NTWindowControllerDelegate)
- (void)windowControllerDidClose:(NTWindowController *)wc;
- (void)windowController:(NTWindowController *)wc sessionDataArrived:(NTSession *)s;
- (void)windowController:(NTWindowController *)wc sessionEnded:(NTSession *)s;
/* A pane's shell is closed: its pid and its master fd (before the close). */
- (void)windowController:(NTWindowController *)wc closedPid:(int)pid fd:(int)fd;
@end

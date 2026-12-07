/*
 * NTPane: one terminal pane. It owns one session, its term view and its scroller.
 *
 * Layout: the scroller sits at the left edge of the pane at full pane height (the NeXTSTEP
 * side), then a 1 px black line (the OPENSTEP frame between a scroller and its content), then
 * the term view at the top at exactly cols*cw x rows*ch. The pane paints the margin with the
 * session's default background. cols and rows come from floor (a small
 * epsilon absorbs float error), at least 1 each. A frame change resizes the session (TIOCSWINSZ).
 *
 * Lifetime (M3 plan, "Objects and ownership"): -teardown detaches the view and closes the
 * session. Every path that drops a pane calls it first. It is idempotent; -dealloc calls it.
 * The session ends inside -[NTSession dataReady:], so the pane only tells its owner
 * (-paneEnded:); the owner removes the pane later (rule 2).
 */
#import <AppKit/AppKit.h>
#import "NTSession.h"
#import "NTTermView.h"

#define NT_MIN_COLS 20
#define NT_MIN_ROWS 5

@interface NTPane : NSView <NTSessionClient>
{
    NTSession *session;          /* retained */
    NTTermView *view;            /* retained, and a subview */
    NSScroller *scroller;        /* retained, and a subview */
    id owner;                    /* not retained: the window controller */
    BOOL tornDown;
    NSString *profileName;       /* retained (a copy): the pane's profile (NTProfile.h) */
    char labelName[256];         /* the tab label with no title: set at -start: (M4.3) */
}
/* The pixels left of the cells: the scroller and the 1 px black line next to it. */
+ (float)edgeWidth;
/* The pane size (pixels) for c x r cells of size cell: the cells plus +edgeWidth. */
+ (NSSize)sizeForCols:(int)c rows:(int)r cell:(NSSize)cell;
/* The same with this pane's cell. */
- (NSSize)sizeForCols:(int)c rows:(int)r;
/* The cell of this pane's view. */
- (NSSize)cellSize;
/* A pane with a session of the size that fits frame f in the cells of profile name (the
   default profile when no profile has that name). The session takes every value of the
   profile (-applyProfileKeys: nil). The shell does not run until -start:. */
- (id)initWithFrame:(NSRect)f owner:(id)o profile:(NSString *)name;
/* The pane's profile name, and its profile (the default profile when the name is gone). */
- (NSString *)profileName;
- (void)setProfileName:(NSString *)name;
- (id)profile;                   /* NTProfile */
/*
 * M4.3: apply the values of the pane's profile (-profile) that keys names (nil: every key) to
 * the open session (the plan, "How an open session takes a change"):
 *   Theme, Colors           nt_theme_apply and the view's selection and cursor-text colours;
 *                           the pane (margin and cells) draws again now when it is on screen
 *   Font, FontSize          the view's faces, cell and baseline. The pane does NOT lay out its
 *                           cells: the caller does that (the window controller keeps cols x rows
 *                           for a one-pane active tab, else the pane floors to its new cell)
 *   CursorShape, CursorBlink  nt_set_cursor_default; the cursor row draws again
 *   Scrollback              nt_set_history (when it differs); the view clamps and draws
 *   AltIsMeta               the view's flag
 * Bell is read at each bell (the window controller). Term, Command, Columns and Rows apply to
 * new sessions only. Returns YES when the cell size changed.
 */
- (BOOL)applyProfileKeys:(NSArray *)keys;
/* The same with the Keys of a notification's userInfo (every key when it has none). */
- (BOOL)applyProfileChange:(NSDictionary *)info;
/* Lay out the view and the scroller in the pane's frame: floor to the view's cell, and resize
   the session (TIOCSWINSZ, SIGWINCH) only when cols or rows change. */
- (void)layoutCells;
/* Starts the profile's Command (empty: the login shell) with its Term in TERM. NO, with the
   reason in *why, when no pty is free. */
- (BOOL)start:(NSString **)why;
- (NTSession *)session;
- (NTTermView *)view;
- (int)cols;
- (int)rows;
/* The OSC 0/2 title of the session (UTF-8, may be empty). */
- (const char *)title;
/* The tab label: the title, else the base name of the program that -start: ran (the login
   shell, or the first word of the profile's Command). UTF-8. */
- (const char *)label;
- (BOOL)isTornDown;
/* Stop the view's timers, close the session (hang up, close the master, reap). Idempotent. */
- (void)teardown;
/* The term view calls it from -becomeFirstResponder. */
- (void)termViewBecameFirstResponder;
@end

/* What a pane tells its owner (the window controller). */
@interface NSObject (NTPaneOwner)
- (void)pane:(NTPane *)p events:(unsigned int)ev;    /* nt_take_events of new data */
- (void)paneEnded:(NTPane *)p;                       /* the child exited; remove the pane later */
- (void)paneBecameActive:(NTPane *)p;                /* its view became the first responder */
@end

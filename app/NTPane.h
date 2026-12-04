/*
 * NTPane: one terminal pane. It owns one session, its term view and its scroller.
 *
 * Layout: the term view sits at the top-left of the pane at exactly cols*cw x rows*ch,
 * the scroller at the right edge at full pane height. The pane paints the margin with the
 * session's default background. cols and rows come from floor (a small epsilon absorbs
 * float error), at least 1 each. A frame change resizes the session (TIOCSWINSZ).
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
    int paneId;                  /* P1, P2, ... in creation order for each window */
    BOOL tornDown;
    NSString *profileName;       /* retained (a copy): the pane's profile (NTProfile.h) */
}
/* The pane size (pixels) for c x r cells of size cell: the cells plus the scroller width. */
+ (NSSize)sizeForCols:(int)c rows:(int)r cell:(NSSize)cell;
/* The same with this pane's cell. */
- (NSSize)sizeForCols:(int)c rows:(int)r;
/* The cell of this pane's view. */
- (NSSize)cellSize;
/* A pane with a session of the size that fits frame f in the cells of profile name (the
   default profile when no profile has that name). The view takes the profile's font and
   theme. The shell does not run until -start:. */
- (id)initWithFrame:(NSRect)f owner:(id)o paneId:(int)n profile:(NSString *)name;
/* The pane's profile name, and its profile (the default profile when the name is gone). */
- (NSString *)profileName;
- (void)setProfileName:(NSString *)name;
- (id)profile;                   /* NTProfile */
/* M4.3: apply a change of the pane's profile (userInfo of NTProfileDidChangeNotification).
   Empty in M4.2. */
- (void)applyProfileChange:(NSDictionary *)info;
/* Starts the login shell. NO, with the reason in *why, when no pty is free. */
- (BOOL)start:(NSString **)why;
- (NTSession *)session;
- (NTTermView *)view;
- (NSScroller *)scroller;
- (int)paneId;
- (int)cols;
- (int)rows;
/* The OSC 0/2 title of the session (UTF-8, may be empty). */
- (const char *)title;
/* The tab label: the title, else the base name of the login shell. UTF-8. */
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

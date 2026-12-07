/*
 * NTTestHook: runs the verbs of a test command file when NEXTERM_TEST names one.
 *
 * Environment:
 *   NEXTERM_TEST        the command file (one verb per line, # starts a comment)
 *   NEXTERM_TEST_DIR    where the hook writes its files (default: the folder of the command file)
 *   NEXTERM_TEST_PROBE  when set: before the verbs, wait (120 s at most) for one key press
 *                       in the view and swallow it. guitest.sh clicks the window and sends it,
 *                       to prove that real keys reach the view.
 *
 * Files in NEXTERM_TEST_DIR:
 *   hook.ready   pid, window frame, screen size and content rect, when the window is up:
 *                "pid N", "window X Y W H", "screen W H", "content X Y W H" (screen
 *                coordinates, origin at the bottom left), "cell W H" (the active pane's cell
 *                in pixels, M4.2)
 *   hook.probe   the probe key, when it arrived
 *   hook.log     each verb with the time since start
 *   hook.result  "PASS" or "FAIL line N: VERB: REASON" (written last, by rename)
 *   hook.fail.dump  the screen dump at a failure
 *   hook.quit    guitest.sh makes this file to stop an app that has finished its verbs
 *
 * Verbs: send TEXT, key NAME [MODS], wait-idle MS, wait-text TEXT SECS, resize COLS ROWS,
 * paste TEXT, dump PATH, dump-view PATH, stats PATH, quit. TEXT takes C escapes
 * (\r \n \t \e \\ \xHH \NNN). paste goes through -[NTTermView pasteString:], the path
 * of Command-V. dump-view writes nt_dump_view at the view's scrollBack.
 * Close tests:
 *   expect-pending   fail unless the session holds bytes that the pty input queue did not take
 *   close            close the window as the close box does. The app then stays up (test mode
 *                    only) and the hook lets go of the window controller, so it can be freed.
 *                    After close, only the no-window verbs below are allowed.
 *   wait-gone SECS   wait until the shell of EVERY pane closed so far is gone (kill 0 gives ESRCH)
 *   expect-closed    fail unless the master fd of every pane closed so far is closed. (A fd
 *                    number that a later pane reuses reads as open: check before new panes.)
 *   expect-reaped [N]
 *                    fail unless the app has reaped every shell closed so far (wait4 WNOHANG
 *                    gives ECHILD). The hook cannot see a zombie any other way: OPENSTEP ps
 *                    does not list zombies, and kill 0 gives ESRCH for one. With N: also fail
 *                    unless exactly N shells closed so far (a close that forgot a pane).
 *                    The window controllers report each closed pane (pid and master fd) to the
 *                    hook, so these three verbs also check panes that closed without "close".
 *   pause SECS       wait SECS
 * A wait that reaches its deadline FAILS the test.
 * An exception in a verb or a wait FAILS the test at once: "exception NAME: REASON" (M5.2).
 *   raise            raises NSInternalInconsistencyException (test/hookneg/raise.cmds)
 *
 * Memory verbs (M5.2, test/soak). "Heap" is the sum of the in-use blocks of every malloc zone,
 * from the libsys walk _NXMallocDumpZones (mstats() returns 1 on OPENSTEP 4.2). The walk
 * prints to fd 1; the hook sends that to NEXTERM_TEST_DIR/hook.heap, reads it and removes it.
 * The heap holds the allocator's own tables too (the free list grows with fragmentation).
 *   mem PATH         append one line to PATH: "t SECS heap BYTES chunks N rss BYTES vsz BYTES
 *                    panes N hist H1,H2,...": seconds since start, the heap, the task's resident
 *                    and virtual size (task_info), the panes of every window and the scrollback
 *                    line count of each pane (window order, then tab order, then tree order)
 *   mem-mark         remember the heap bytes now
 *   expect-mem MAXKB fail unless the heap grew at most MAXKB KB since mem-mark (both numbers
 *                    in the message; a mem-mark must come first)
 *   findpanel-close  performClose: on the Find panel (its close box; M5.2 churn)
 *
 * Every verb above acts on the active pane of the active tab of the hook's window
 * (-[NTWindowController view] and -session).
 *
 * M3 verbs:
 *   dump-layout PATH     the layout dump (below); also written to hook.layout
 *   dump-pane ID PATH    nt_dump of pane ID (P1, P2, ...) of the hook's window, no focus change
 *   wait-count windows|tabs|panes N SECS
 *                        wait until the count is N: windows of the app, tabs of the hook's
 *                        window, panes of its active tab (0 when the hook has no window)
 *   allow-exit           after it, a shell exit or a window close does not fail the test, and
 *                        the app stays up until quit (the hook lets go of a closed window)
 *   keyequiv CHAR [shift]
 *                        a Command key event (CHAR in characters and charactersIgnoringModifiers,
 *                        as test/KEYS.txt measured; give the shifted character, K or {, with
 *                        shift) to [[NSApp mainMenu] performKeyEquivalent:]. Fails unless YES.
 *
 * M3.3 verbs (close confirm and pty limit, NTAlert.h):
 *   confirm-next yes|no  the next confirm returns this answer without a panel; the hook
 *                        records its text. A confirm with no answer armed shows the real
 *                        (modal) panel: the log gets "confirm shown: TEXT" before it and
 *                        "confirm answered: yes|no" after it (confirmreal presses Return).
 *   expect-confirm TEXT|none
 *                        fail unless a confirm came since the last expect-confirm and the
 *                        newest one holds TEXT; "none": fail if any confirm came. Also fails
 *                        when a confirm-next answer is still unused.
 *   expect-alert TEXT    fail unless an alert came since the last expect-alert and the newest
 *                        one holds TEXT. In test mode an alert is recorded, never modal.
 *   fail-next-spawn      the next pty spawn fails as "no free pty" (+[NTSession failNextSpawn])
 * The close verb and "tab-click N close" do not fail when a confirm answered no (the window
 * or tab stays); the log says "cancelled by the confirm". newtab and newwindow do not fail
 * when nothing was made and an alert came (no free pty); the log says so.
 *
 * With no window (after close, or after the last window closed under allow-exit) only pause,
 * wait-gone, expect-closed, expect-reaped, wait-count, dump-layout, allow-exit, newwindow,
 * window, confirm-next, expect-confirm, expect-alert, fail-next-spawn and quit run
 * (newwindow and window: NTTestHookTabs.m, M3.1).
 * quit, hook.quit and a failure terminate the app without the quit confirm (-skipsQuitConfirm).
 *
 * Layout dump (one line each; the units fill in more lines, the format stays):
 *   windows N current I                      I: the hook's window, "none" when it has none
 *   window I key|nokey tabs N active T bar yes|no content WxH title "TITLE"
 *   tab T panes N active P<n> mark yes|no label "LABEL"
 *   tree T EXPR                              P<n>, V(a,b) side by side, H(a,b) stacked
 *   pane P<n> tab T COLSxROWS at X,Y size WxH [active] [focus]
 * X,Y: the pane's top-left in the window content view (top-left origin, pixels). active: the
 * tab's active pane; focus: the first responder of a key window. Strings in quotes, with
 * " and \ escaped by \. No pids and no screen positions, so the dump is stable.
 *
 * Other verbs go to the category dispatchers in turn: NTTestHookView.m (scrollback view,
 * M2.4), NTTestHookInput.m (mouse, pasteboard, Services, drop, M2.5), NTTestHookFind.m
 * (Find, M2.6), NTTestHookTabs.m (tabs and windows, M3.1), NTTestHookPanes.m (split
 * panes, M3.2), NTTestHookPrefs.m (profiles and themes, M4.2), NTTestHookApply.m (M4.3) and
 * NTTestHookPanel.m (M4.4). A verb that none of them takes fails as "unknown verb".
 */
#import <AppKit/AppKit.h>
#import "NTWindowController.h"

/* Wait states (the state ivar). W_PBOARD asks -pboardWaitDone (NTTestHookInput.m). */
enum { W_NONE, W_PROBE, W_IDLE, W_TEXT, W_GONE, W_PAUSE, W_PBOARD, W_COUNT };

/* Closed shells that the hook remembers (wait-gone, expect-closed, expect-reaped). */
#define NT_MAX_CLOSED 256        /* test/soak/churn.cmds closes 165 shells */

/* The result of a category dispatcher: not its verb, or the result of -exec:. */
#define NT_VERB_NOTMINE (-1)
#define NT_VERB_STOP    0        /* the verb failed or ended the test */
#define NT_VERB_GO      1

/* Decode C escapes in place (\r \n \t \e \a \b \\ \xHH \NNN). Returns the length. */
int NTTestUnescape(char *s);

@interface NTTestHook : NSObject
{
    NTWindowController *wc;      /* retained; nil after its window closed */
    int closedByVerb, allowExit, terminating;
    int closedPids[NT_MAX_CLOSED], closedFds[NT_MAX_CLOSED], nClosed;
    int countKind, countN;       /* W_COUNT: 0 windows, 1 tabs, 2 panes */
    int confirmNext;             /* confirm-next: 1 yes, 0 no, -1 none armed */
    int confirmSerial, confirmsSince, lastConfirmAnswer;   /* every confirm; since expect-confirm */
    int alertSerial, alertsSince;
    char lastConfirm[300], lastAlert[300];
    char **lines;
    int nlines, pc, state, finished;
    char path[1024], dir[1024];
    double t0, verbStart, deadline, idleSecs, lastWaitMs;
    char waitText[512];
    NSTimer *timer;
    unsigned long memMark;       /* mem-mark: heap bytes; memMarked: 1 after mem-mark */
    int memMarked;
}
- (id)initWithFile:(const char *)file controller:(NTWindowController *)c;
- (void)begin;
- (void)sessionData;
- (void)sessionEnded;
/* YES after the close verb or allow-exit: the app must not quit when its last window closes. */
- (BOOL)keepsAppAlive;
/* The app delegate: a pane's shell closed (pid, master fd before the close); a window closed.
   Neither runs the next verbs (they come inside a close or a read): the 20 ms tick does. */
- (void)shellClosedPid:(int)pid fd:(int)fd;
- (void)windowClosed:(NTWindowController *)c;
/* YES once the hook terminates the app (quit, hook.quit, a failure): no quit confirm (M3.3). */
- (BOOL)skipsQuitConfirm;
/* The hook's window (retained). M3.1 switches it (newwindow, window N). */
- (NTWindowController *)controller;
- (void)setController:(NTWindowController *)c;

/* For the category files. */
- (void)check;                   /* test the wait state now */
- (void)step;                    /* run verbs until a wait or the end */
- (void)fail:(const char *)reason;
- (void)log:(const char *)what;
- (void)absPath:(const char *)p into:(char *)res;   /* relative to NEXTERM_TEST_DIR */
- (char *)dumpText;              /* nt_dump in a malloc'd buffer */
- (int)writeDump:(const char *)p;
@end

/*
 * Verb dispatchers, one for each category file. verb is the first word of the line.
 * rest is the text after the verb with one space removed (strip more if the verb wants).
 * Each returns NT_VERB_NOTMINE for a verb that is not its own.
 */
@interface NTTestHook (View)
- (int)viewVerb:(const char *)verb rest:(char *)rest;
@end

@interface NTTestHook (Input)
- (int)inputVerb:(const char *)verb rest:(char *)rest;
/* W_PBOARD: YES when the wait is over. The deadline is the hook's (a timeout fails). */
- (BOOL)pboardWaitDone;
@end

@interface NTTestHook (Find)
- (int)findVerb:(const char *)verb rest:(char *)rest;
@end

@interface NTTestHook (Tabs)
- (int)tabsVerb:(const char *)verb rest:(char *)rest;
@end

@interface NTTestHook (Panes)
- (int)panesVerb:(const char *)verb rest:(char *)rest;
@end

/* M4.2: profiles and themes (NTTestHookPrefs.m). */
@interface NTTestHook (Prefs)
- (int)prefsVerb:(const char *)verb rest:(char *)rest;
@end

/* M4.3: live apply (NTTestHookApply.m). Empty in M4.2. */
@interface NTTestHook (Apply)
- (int)applyVerb:(const char *)verb rest:(char *)rest;
@end

/* M4.4: the Preferences panel (NTTestHookPanel.m). Empty in M4.2. */
@interface NTTestHook (Panel)
- (int)panelVerb:(const char *)verb rest:(char *)rest;
@end

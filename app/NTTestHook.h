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
 *                coordinates, origin at the bottom left)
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
 *                    After close, only pause, wait-gone, expect-closed, expect-reaped and quit
 *                    are allowed.
 *   wait-gone SECS   wait until the shell process of the closed window is gone (kill 0 gives ESRCH)
 *   expect-closed    fail unless the master fd of the closed window is closed
 *   expect-reaped    fail unless the app has reaped that shell (wait4 WNOHANG gives ECHILD).
 *                    The hook cannot see a zombie any other way: OPENSTEP ps does not list
 *                    zombies, and kill 0 gives ESRCH for one.
 *   pause SECS       wait SECS
 * A wait that reaches its deadline FAILS the test. newtab and split fail as
 * "not in this build" (M3).
 *
 * Other verbs go to the category dispatchers in turn: NTTestHookView.m (scrollback view,
 * M2.4), NTTestHookInput.m (mouse, pasteboard, Services, drop, M2.5) and NTTestHookFind.m
 * (Find, M2.6). A verb that none of them takes fails as "unknown verb".
 */
#import <AppKit/AppKit.h>
#import "NTWindowController.h"

/* Wait states (the state ivar). W_PBOARD asks -pboardWaitDone (NTTestHookInput.m). */
enum { W_NONE, W_PROBE, W_IDLE, W_TEXT, W_GONE, W_PAUSE, W_PBOARD };

/* The result of a category dispatcher: not its verb, or the result of -exec:. */
#define NT_VERB_NOTMINE (-1)
#define NT_VERB_STOP    0        /* the verb failed or ended the test */
#define NT_VERB_GO      1

/* Decode C escapes in place (\r \n \t \e \a \b \\ \xHH \NNN). Returns the length. */
int NTTestUnescape(char *s);

@interface NTTestHook : NSObject
{
    NTWindowController *wc;      /* retained; nil after the close verb */
    int closedByVerb, gonePid, closedFd;
    char **lines;
    int nlines, pc, state, finished;
    char path[1024], dir[1024];
    double t0, verbStart, deadline, idleSecs, lastWaitMs;
    char waitText[512];
    NSTimer *timer;
}
- (id)initWithFile:(const char *)file controller:(NTWindowController *)c;
- (void)begin;
- (void)sessionData;
- (void)sessionEnded;
/* YES after the close verb: the app must not quit when its last window closes. */
- (BOOL)keepsAppAlive;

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

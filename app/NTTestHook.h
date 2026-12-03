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
 *   hook.ready   pid, window frame and screen size, when the window is up
 *   hook.probe   the probe key, when it arrived
 *   hook.log     each verb with the time since start
 *   hook.result  "PASS" or "FAIL line N: VERB: REASON" (written last, by rename)
 *   hook.fail.dump  the screen dump at a failure
 *   hook.quit    guitest.sh makes this file to stop an app that has finished its verbs
 *
 * Verbs: send TEXT, key NAME [MODS], wait-idle MS, wait-text TEXT SECS, resize COLS ROWS,
 * paste TEXT, dump PATH, stats PATH, quit. TEXT takes C escapes (\r \n \t \e \\ \xHH \NNN).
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
 * A wait that reaches its deadline FAILS the test. mouse, newtab and split fail as
 * "not in this build" (M2, M3).
 */
#import <AppKit/AppKit.h>
#import "NTWindowController.h"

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
@end

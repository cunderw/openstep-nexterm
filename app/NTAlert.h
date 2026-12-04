/*
 * NTAlert: the close and quit confirm, and the alert (M3.3).
 *
 * A confirm asks before a close or a quit ends a program that runs in a pane. Its panel has
 * two buttons: the action (the default button: Return presses it) and Cancel.
 * An alert tells why nothing was made (no free pseudo-terminal); it has one button, OK.
 *
 * Test mode: the test hook is the observer. An alert goes to the observer and never shows
 * a panel: a modal panel stops the hook's timer. A confirm asks the observer first; the
 * observer gives the answer of "confirm-next", or -1 to show the real panel (confirmreal).
 */
#import <AppKit/AppKit.h>

@interface NTAlert : NSObject
/* YES when the user pressed the action button (button, the default), NO for Cancel. */
+ (BOOL)confirm:(NSString *)text button:(NSString *)button;
/* A confirm for n panes that run a program: "N pane(s) run(s) a program. QUESTION". */
+ (BOOL)confirmPanes:(int)n question:(NSString *)q button:(NSString *)button;
+ (void)alert:(NSString *)text;
/* The test hook (not retained). nil: real panels for every confirm and alert. */
+ (void)setObserver:(id)o;
@end

/* What the observer (NTTestHook) does. */
@interface NSObject (NTAlertObserver)
/* The answer for this confirm: 1 action, 0 Cancel, or -1 to show the panel. */
- (int)confirmAnswerFor:(NSString *)text;
/* The panel is about to show (no answer given); then the user's answer. */
- (void)confirmWillShow:(NSString *)text;
- (void)confirmShown:(NSString *)text answer:(BOOL)yes;
/* An alert in test mode: recorded, no panel. */
- (void)alertShown:(NSString *)text;
@end

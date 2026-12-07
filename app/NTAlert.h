/*
 * NTAlert: the close and quit confirm, and the alert (M3.3).
 *
 * A confirm asks before a close or a quit ends a program that runs in a pane. Its panel has
 * two buttons: the action (the default button: Return presses it) and Cancel. The panel
 * title is the action too (Close, Quit): a NeXT panel names the command that opened it.
 * An alert tells why nothing was made (no free pseudo-terminal); it has one button, OK, and
 * the title NeXTerm.
 */
#import <AppKit/AppKit.h>

@interface NTAlert : NSObject
/* YES when the user pressed the action button (button, the default), NO for Cancel.
   button is also the panel title. */
+ (BOOL)confirm:(NSString *)text button:(NSString *)button;
/* A confirm for n panes that run a program: "N pane(s) run(s) a program. QUESTION". */
+ (BOOL)confirmPanes:(int)n question:(NSString *)q button:(NSString *)button;
+ (void)alert:(NSString *)text;
@end

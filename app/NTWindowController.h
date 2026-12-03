/*
 * NTWindowController: one terminal window with one session.
 */
#import <AppKit/AppKit.h>
#import "NTSession.h"
#import "NTTermView.h"

@interface NTWindowController : NSObject <NTSessionClient>
{
    NSWindow *window;
    NTSession *session;
    NTTermView *view;
    id delegate;                 /* gets -windowControllerDidClose: and -sessionDataArrived: */
    BOOL closing;
}
- (id)initWithCols:(int)c rows:(int)r delegate:(id)d;
/* Starts the shell and shows the window. NO when no pty is free (a panel told the user). */
- (BOOL)start;
- (NSWindow *)window;
- (NTSession *)session;
- (NTTermView *)view;
/* Resize the window to c x r cells (the same path as a user resize). */
- (void)setCols:(int)c rows:(int)r;
@end

@interface NSObject (NTWindowControllerDelegate)
- (void)windowControllerDidClose:(NTWindowController *)wc;
- (void)windowController:(NTWindowController *)wc sessionDataArrived:(NTSession *)s;
- (void)windowController:(NTWindowController *)wc sessionEnded:(NTSession *)s;
@end

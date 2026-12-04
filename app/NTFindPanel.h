/*
 * NTFindPanel: the Find panel (M2.6). One shared object for the app.
 *
 * The Find menu items (NTAppDelegate.m) have this object as their target. The panel
 * is built in code on first use: a text field, an "Ignore Case" switch (on at the
 * start), Previous and Next buttons and a status field. The buttons and Return in the
 * text field call the same actions as the menu items.
 *
 * The search runs in the terminal of the main window (nt_search: scrollback and
 * screen; on the alternate screen, the screen only). It starts after the selection, or
 * at the bottom of the screen when there is none: Find Next passes the end of the
 * selection, Find Previous its start. With no selection, Find Next wraps at once, so
 * its first hit is the oldest one; Find Previous gives the newest one. A hit
 * becomes the selection (it draws inverse) and the view scrolls to it. No hit: a beep
 * and "Not found" in the status field. The selection does not change then.
 *
 * Enter Selection puts the selected text in the text field. Jump to Selection scrolls
 * the view to the selection.
 *
 * This object is the panel's delegate. It takes Shell > Close (Command-w, closeActive:)
 * when the panel is key, and closes the panel, not a terminal pane (M4.4).
 */
#import <AppKit/AppKit.h>

/* -result: the result of the last search since -clearResult (for the test hook). */
#define NT_FIND_NONE     0
#define NT_FIND_FOUND    1
#define NT_FIND_NOTFOUND 2

@interface NTFindPanel : NSObject
{
    NSPanel *panel;              /* made on first use */
    NSTextField *findField, *status;
    NSButton *caseSwitch, *prevButton, *nextButton;
    int result;
}
+ (NTFindPanel *)sharedPanel;
/* The Find menu actions. */
- (void)orderFrontFindPanel:(id)sender;
- (void)findNext:(id)sender;
- (void)findPrevious:(id)sender;
- (void)enterSelection:(id)sender;
- (void)jumpToSelection:(id)sender;
/* For the test hook (NTTestHookFind.m). Each one makes the panel first. */
- (void)setFindString:(NSString *)s;
- (NSString *)findString;
- (void)setIgnoreCase:(BOOL)flag;
- (NSButton *)nextButton;
- (NSButton *)previousButton;
- (NSString *)statusText;
- (void)clearResult;
- (int)result;
- (NSPanel *)panel;              /* nil before the first use */
@end

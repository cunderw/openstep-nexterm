/*
 * NTFindPanel.m: the Find panel and the Find menu actions (rules in NTFindPanel.h).
 */
#import "NTFindPanel.h"
#import "NTWindowController.h"
#import "NTUTF8.h"
#include <stdlib.h>

#define PW 340.0                 /* the content size of the panel */
#define PH 106.0

/* A text field that shows a label: no border, no background, not editable. */
static NSTextField *labelField(NSRect r, NSString *text)
{
    NSTextField *f = [[NSTextField alloc] initWithFrame:r];
    [f setStringValue:text];
    [f setEditable:NO];
    [f setSelectable:NO];
    [f setBezeled:NO];
    [f setBordered:NO];
    [f setDrawsBackground:NO];
    return f;
}

static NSButton *pushButton(NSRect r, NSString *title, id target, SEL action)
{
    NSButton *b = [[NSButton alloc] initWithFrame:r];
    [b setTitle:title];
    [b setTarget:target];
    [b setAction:action];
    return b;
}

@implementation NTFindPanel

+ (NTFindPanel *)sharedPanel
{
    static NTFindPanel *shared = nil;
    if (!shared) shared = [[NTFindPanel alloc] init];
    return shared;
}

/* Build the panel once. It stays for the life of the app (the close box only hides it). */
- (void)makePanel
{
    NSRect s = [[NSScreen mainScreen] frame];
    NSView *cv;
    NSTextField *label;

    if (panel) return;
    /* At the bottom right of the screen, left of the dock. */
    panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(s.size.width - PW - 100, 60, PW, PH)
        styleMask:NSTitledWindowMask | NSClosableWindowMask backing:NSBackingStoreBuffered defer:NO];
    [panel setTitle:@"Find"];
    [panel setReleasedWhenClosed:NO];
    [panel setDelegate:self];    /* Command-w with the panel key: -closeActive: below */
    cv = [panel contentView];

    label = labelField(NSMakeRect(8, 74, 44, 21), @"Find:");
    [label setAlignment:NSRightTextAlignment];
    [cv addSubview:label];
    [label release];
    findField = [[NSTextField alloc] initWithFrame:NSMakeRect(58, 72, PW - 68, 24)];
    [findField setTarget:self];
    [findField setAction:@selector(findNext:)];
    [cv addSubview:findField];
    [findField release];             /* the content view keeps it */

    caseSwitch = [[NSButton alloc] initWithFrame:NSMakeRect(58, 44, 110, 20)];
    [caseSwitch setButtonType:NSSwitchButton];
    /* a switch made in code draws its box over the centred title without these */
    [caseSwitch setImagePosition:NSImageLeft];
    [caseSwitch setAlignment:NSLeftTextAlignment];
    [caseSwitch setTitle:@"Ignore Case"];
    [caseSwitch setState:1];
    [cv addSubview:caseSwitch];
    [caseSwitch release];
    status = labelField(NSMakeRect(176, 44, PW - 186, 20), @"");
    [cv addSubview:status];
    [status release];

    prevButton = pushButton(NSMakeRect(PW - 188, 10, 86, 24), @"Previous", self, @selector(findPrevious:));
    [cv addSubview:prevButton];
    [prevButton release];
    nextButton = pushButton(NSMakeRect(PW - 96, 10, 86, 24), @"Next", self, @selector(findNext:));
    [cv addSubview:nextButton];
    [nextButton release];
    [panel setInitialFirstResponder:findField];
}

/* The window controller of the main window, or nil. The panel never becomes main. */
- (NTWindowController *)terminal
{
    id d = [[NSApp mainWindow] delegate];
    if (!d || ![d isKindOfClass:[NTWindowController class]] || ![d session] || ![[d session] term])
        return nil;
    return d;
}

/* Bring the cells (x0, l0) .. (x1, l1) into view, start last, and draw every row. */
- (void)reveal:(NTWindowController *)wc from:(int)l0 to:(int)l1
{
    NTTermView *v = [wc view];
    /* the core marks no cells dirty for a new selection, and -revealLine: does not draw
       when the line is in view already */
    nt_mark_all_dirty([[wc session] term]);
    [v revealLine:l1];
    [v revealLine:l0];
    [v drawFrameNow];
}

- (void)find:(BOOL)back
{
    NTWindowController *wc;
    nt_term *t;
    char *needle;
    int len, x0, l0, x1, l1, fx, fl, flags, hit = 0;

    [self makePanel];
    wc = [self terminal];
    needle = NTUTF8Bytes([findField stringValue], &len);
    if (wc && len > 0) {
        t = [[wc session] term];
        /* Forward from the end of the selection, back from its start: a back search
           from the end would find the same hit again. No selection: the bottom right. */
        if (nt_sel_get(t, &x0, &l0, &x1, &l1)) {
            fx = back ? x0 : x1;
            fl = back ? l0 : l1;
        } else {
            fx = nt_cols(t);
            fl = nt_rows(t) - 1;
        }
        flags = (back ? NT_FIND_BACK : 0) | ([caseSwitch state] ? 0 : NT_FIND_CASE);
        hit = nt_search(t, needle, len, flags, fx, fl, &x0, &l0, &x1, &l1);
        if (hit) {
            nt_sel_set(t, x0, l0, x1, l1);
            [self reveal:wc from:l0 to:l1];
        }
    }
    free(needle);
    if (hit) {
        result = NT_FIND_FOUND;
        [status setStringValue:@""];
    } else {
        result = NT_FIND_NOTFOUND;
        [status setStringValue:@"Not found"];
        NSBeep();
    }
    /* Return ends the editing of the field, so a second Return would do nothing.
       Select the text again: each Return in the panel is one more Find Next. */
    if ([panel isKeyWindow]) [findField selectText:nil];
}

- (void)orderFrontFindPanel:(id)sender
{
    [self makePanel];
    [panel makeKeyAndOrderFront:nil];
    [findField selectText:nil];
}

- (void)findNext:(id)sender { [self find:NO]; }
- (void)findPrevious:(id)sender { [self find:YES]; }

- (void)enterSelection:(id)sender
{
    NTWindowController *wc;
    nt_term *t;
    char dummy[1], *buf;
    int n;

    [self makePanel];
    wc = [self terminal];
    t = wc ? [[wc session] term] : 0;
    if (!t || !nt_sel_get(t, 0, 0, 0, 0)) { NSBeep(); return; }
    n = nt_sel_text(t, dummy, 1);
    buf = (char *)malloc(n + 1);
    nt_sel_text(t, buf, n + 1);
    [findField setStringValue:NTUTF8String(buf, n)];
    free(buf);
}

- (void)jumpToSelection:(id)sender
{
    NTWindowController *wc = [self terminal];
    nt_term *t = wc ? [[wc session] term] : 0;
    int x0, l0, x1, l1;

    if (!t || !nt_sel_get(t, &x0, &l0, &x1, &l1)) { NSBeep(); return; }
    [self reveal:wc from:l0 to:l1];
}

/* Shell > Close (Command-w) with the panel key. The delegate of the key window gets the action
   before the main window, so this closes the panel, not a terminal pane. */
- (void)closeActive:(id)sender
{
    if ([panel isKeyWindow]) [panel performClose:sender];
    else NSBeep();
}

/* ------------------------------------------------------------- test hook */

- (NSPanel *)panel { return panel; }

- (void)setFindString:(NSString *)s { [self makePanel]; [findField setStringValue:s]; }
- (NSString *)findString { [self makePanel]; return [findField stringValue]; }
- (void)setIgnoreCase:(BOOL)flag { [self makePanel]; [caseSwitch setState:flag ? 1 : 0]; }
- (NSButton *)nextButton { [self makePanel]; return nextButton; }
- (NSButton *)previousButton { [self makePanel]; return prevButton; }
- (NSString *)statusText { [self makePanel]; return [status stringValue]; }
- (void)clearResult { result = NT_FIND_NONE; }
- (int)result { return result; }

@end

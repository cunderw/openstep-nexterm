/*
 * NTTermViewInput.m: the input category of NTTermView: mouse, selection,
 * Copy and Paste, Services and file drag.
 *
 * Mouse. There is no modal tracking loop: mouseDown:, mouseDragged: and mouseUp:
 * each do one step, so the test hook can send the same events. A left press that made
 * this view the first responder (a click in an inactive pane) only focuses the pane: it
 * takes no route, so its drag and release do nothing. Else the press decides the route,
 * and the drag and the release follow it:
 *   - a mouse mode (?9, ?1000, ?1002, ?1003) and no Shift: report bytes (nt_mouse).
 *     The right button is button 2 then; with no mouse mode it shows the menu.
 *   - else select. One click clears the selection and keeps the cell as the anchor;
 *     the first drag to another cell starts a character selection there. Two clicks
 *     select a word, three a line. Shift-click and Shift-drag extend the selection
 *     (from the anchor when there is none). A selection does not copy.
 * The core keeps the selection in line space (nt.h); a view row is line
 * row - scrollBack. The core marks no cells dirty for a selection, so each change
 * here redraws the whole view.
 */
#import "NTTermView.h"
#import "NTUTF8.h"
#include <stdlib.h>
#include <string.h>

enum { ROUTE_NONE, ROUTE_REPORT, ROUTE_SELECT };

/* One mouse press at a time in the app, so the tracking state is static
   (a category cannot add instance variables). */
static int route = ROUTE_NONE;
static int downButton;           /* the reported button (0 left, 2 right) */
static int dragStarted;          /* a one-click press: the selection started */
static NTTermView *anchorView;   /* not retained; compared only */
static int anchorX, anchorLine;  /* the last one-click cell, in line space ... */
static unsigned long anchorPushed;   /* ... at this nt_history_pushed, */
static int anchorCols, anchorRows, anchorAlt;   /* at this size and screen, */
static unsigned int anchorCh;    /* with this character in the cell */

/* The character in cell (x, line), 0 when the cell is blank or out of range. */
static unsigned int cellCh(nt_term *t, int x, int line)
{
    int n;
    const nt_cell *c = nt_line(t, line, &n);
    return c && x >= 0 && x < n ? c[x].ch : 0;
}

@implementation NTTermView (Input)

/* The cell under the event: column and view row, clamped to the screen. */
- (void)cellOf:(NSEvent *)ev x:(int *)x row:(int *)row
{
    nt_term *t = [session term];
    NSPoint p = [self convertPoint:[ev locationInWindow] fromView:nil];
    int c = (int)(p.x / cw), r = nt_rows(t) - 1 - (int)(p.y / ch);

    if (p.x < 0) c = 0;
    if (p.y < 0) r = nt_rows(t) - 1;
    if (c > nt_cols(t) - 1) c = nt_cols(t) - 1;
    if (r < 0) r = 0;
    if (r > nt_rows(t) - 1) r = nt_rows(t) - 1;
    *x = c;
    *row = r;
}

- (void)selectionChanged
{
    nt_mark_all_dirty([session term]);
    [self scheduleFrame];
}

- (void)report:(int)event button:(int)button event:(NSEvent *)ev
{
    unsigned int f = [ev modifierFlags];
    int x, y, n, mods = 0;
    char buf[64];

    [self cellOf:ev x:&x row:&y];
    if (f & NSControlKeyMask) mods |= NT_MOD_CTRL;
    if (f & NSAlternateKeyMask) mods |= NT_MOD_META;
    n = nt_mouse([session term], event, button, x, y, mods, buf, sizeof(buf));
    if (n > 0) [session write:buf length:n];
}

- (void)setAnchorX:(int)x line:(int)line
{
    nt_term *t = [session term];
    anchorView = self;
    anchorX = x;
    anchorLine = line;
    anchorPushed = nt_history_pushed(t);
    anchorCols = nt_cols(t);
    anchorRows = nt_rows(t);
    anchorAlt = nt_mode(t, NT_MODE_ALT_SCREEN);
    anchorCh = cellCh(t, x, line);
}

- (void)forgetAnchor
{
    if (anchorView == self) anchorView = nil;
}

/* The anchor in line space now (lines move up with each push into the scrollback).
   It is gone after a resize, a screen switch, an eviction, or when its cell held a
   character that is not there now. The last one covers RIS, which the view cannot
   see (RIS blanks the screen). A blank anchor cell may fill (a typed command). */
- (BOOL)anchorX:(int *)x line:(int *)line
{
    nt_term *t = [session term];
    if (anchorView != self) return NO;
    *x = anchorX;
    *line = anchorLine - (int)(long)(nt_history_pushed(t) - anchorPushed);
    if (anchorCols != nt_cols(t) || anchorRows != nt_rows(t) ||
        anchorAlt != nt_mode(t, NT_MODE_ALT_SCREEN) || *line < -nt_history_count(t) ||
        (anchorCh && anchorCh != cellCh(t, *x, *line))) {
        anchorView = nil;
        return NO;
    }
    return YES;
}

- (void)mouseDown:(NSEvent *)ev
{
    nt_term *t;
    int x, y, line, ax, al, clicks;

    [[self window] makeKeyAndOrderFront:nil];
    /* The click that made this pane active only focuses it: no selection, no report
       (M3 plan, owner question 5). Ask on every press: it clears the stored click. */
    if ([self takeActivatingClick:ev]) {
        route = ROUTE_NONE;
        return;
    }
    if (!session) return;
    t = [session term];
    if (nt_mouse_mode(t) && !([ev modifierFlags] & NSShiftKeyMask)) {
        route = ROUTE_REPORT;
        downButton = 0;
        [self report:NT_MOUSE_PRESS button:0 event:ev];
        return;
    }
    route = ROUTE_SELECT;
    [self cellOf:ev x:&x row:&y];
    line = y - [self scrollBack];   /* the getter follows pushes since the last frame */
    clicks = [ev clickCount];
    dragStarted = 1;
    if ([ev modifierFlags] & NSShiftKeyMask) {
        if (!nt_sel_get(t, 0, 0, 0, 0)) {
            if ([self anchorX:&ax line:&al]) nt_sel_start(t, ax, al, NT_SEL_CHAR);
            else nt_sel_start(t, x, line, NT_SEL_CHAR);
        }
        nt_sel_extend(t, x, line);
    } else if (clicks >= 3) {
        nt_sel_start(t, x, line, NT_SEL_LINE);
    } else if (clicks == 2) {
        nt_sel_start(t, x, line, NT_SEL_WORD);
    } else {
        nt_sel_clear(t);
        [self setAnchorX:x line:line];
        dragStarted = 0;
    }
    [self selectionChanged];
}

- (void)mouseDragged:(NSEvent *)ev
{
    nt_term *t;
    int x, y, line, ax, al;

    if (!session) return;
    t = [session term];
    if (route == ROUTE_REPORT) {
        if (downButton == 0) [self report:NT_MOUSE_DRAG button:0 event:ev];
        return;
    }
    if (route != ROUTE_SELECT) return;
    [self cellOf:ev x:&x row:&y];
    line = y - [self scrollBack];
    if (!dragStarted) {
        if (![self anchorX:&ax line:&al] || (ax == x && al == line)) return;
        nt_sel_start(t, ax, al, NT_SEL_CHAR);
        dragStarted = 1;
    }
    nt_sel_extend(t, x, line);
    [self selectionChanged];
}

- (void)mouseUp:(NSEvent *)ev
{
    if (route == ROUTE_REPORT && downButton == 0 && session)
        [self report:NT_MOUSE_RELEASE button:0 event:ev];
    route = ROUTE_NONE;
}

- (void)rightMouseDown:(NSEvent *)ev
{
    if (session && nt_mouse_mode([session term]) && !([ev modifierFlags] & NSShiftKeyMask)) {
        route = ROUTE_REPORT;
        downButton = 2;
        [self report:NT_MOUSE_PRESS button:2 event:ev];
        return;
    }
    [super rightMouseDown:ev];
}

- (void)rightMouseDragged:(NSEvent *)ev
{
    if (route == ROUTE_REPORT && downButton == 2) {
        if (session) [self report:NT_MOUSE_DRAG button:2 event:ev];
        return;
    }
    [super rightMouseDragged:ev];
}

- (void)rightMouseUp:(NSEvent *)ev
{
    if (route == ROUTE_REPORT && downButton == 2) {
        if (session) [self report:NT_MOUSE_RELEASE button:2 event:ev];
        route = ROUTE_NONE;
        return;
    }
    [super rightMouseUp:ev];
}

/* ------------------------------------------------------------ paste */

/* Every paste comes here: Command-V, Services, file drop and the paste verb. */
- (void)pasteString:(NSString *)str
{
    char *s, *buf;
    int len, n;

    if (!session || !str) return;
    s = NTUTF8Bytes(str, &len);
    buf = (char *)malloc(len + 12);
    n = nt_paste([session term], s, len, buf, len + 12);
    [self scrollToBottom];
    if (n > 0) [session write:buf length:n];
    free(buf);
    free(s);
}

- (void)insertFilenames:(NSArray *)names
{
    NSMutableString *s = [NSMutableString string];
    int i, n, len;
    char *path, *q, dummy[1];

    for (i = 0; i < (int)[names count]; i++) {
        path = NTUTF8Bytes([names objectAtIndex:i], &len);
        n = nt_shell_quote(path, dummy, 1);
        q = (char *)malloc(n + 1);
        nt_shell_quote(path, q, n + 1);
        [s appendString:NTUTF8String(q, n)];
        [s appendString:@" "];
        free(q);
        free(path);
    }
    if ([s length]) [self pasteString:s];
}

- (NSPasteboard *)pasteboard
{
    if (!pboard) {
        const char *test = getenv("NEXTERM_TEST");
        pboard = [(test && test[0] ? [NSPasteboard pasteboardWithName:@"NeXTermTest"]
                                   : [NSPasteboard generalPasteboard]) retain];
    }
    return pboard;
}

/* -------------------------------------------------- Copy, Paste, Select All */

/* The selected text, or nil when there is no selection. */
- (NSString *)selectionString
{
    nt_term *t;
    char dummy[1], *buf;
    int n;
    NSString *s;

    if (!session) return nil;
    t = [session term];
    if (!nt_sel_get(t, 0, 0, 0, 0)) return nil;
    n = nt_sel_text(t, dummy, 1);
    buf = (char *)malloc(n + 1);
    nt_sel_text(t, buf, n + 1);
    s = NTUTF8String(buf, n);
    free(buf);
    return s;
}

- (BOOL)putSelectionOn:(NSPasteboard *)pb
{
    NSString *s = [self selectionString];
    if (!s) return NO;
    [pb declareTypes:[NSArray arrayWithObject:NSStringPboardType] owner:nil];
    return [pb setString:s forType:NSStringPboardType];
}

- (void)copy:(id)sender
{
    [self putSelectionOn:[self pasteboard]];
}

- (void)paste:(id)sender
{
    NSPasteboard *pb = [self pasteboard];
    if ([[pb types] containsObject:NSStringPboardType])
        [self pasteString:[pb stringForType:NSStringPboardType]];
}

/* All lines from the oldest in the scrollback to the last line that is not blank. */
- (void)selectAll:(id)sender
{
    nt_term *t;
    const nt_cell *c;
    int line, first, n, x;

    if (!session) return;
    t = [session term];
    /* the alternate screen has no scrollback: the view cannot show the main history there */
    first = nt_mode(t, NT_MODE_ALT_SCREEN) ? 0 : -nt_history_count(t);
    for (line = nt_rows(t) - 1; line >= first; line--) {
        c = nt_line(t, line, &n);
        for (x = 0; c && x < n; x++) if (c[x].ch != 0 && c[x].ch != ' ') break;
        if (c && x < n) break;
    }
    if (line < first) nt_sel_clear(t);
    else nt_sel_set(t, 0, first, nt_cols(t) - 1, line);
    [self selectionChanged];
}

/* Paste stays on: a check of the pasteboard would ask pbs at each menu update. */
- (BOOL)validateMenuItem:(id <NSMenuItem>)item
{
    SEL a = [item action];
    if (a == @selector(copy:)) return session && nt_sel_get([session term], 0, 0, 0, 0);
    if (a == @selector(paste:) || a == @selector(selectAll:)) return session != nil;
    return YES;
}

/* ---------------------------------------------------------- Services */

- (id)validRequestorForSendType:(NSString *)sendType returnType:(NSString *)returnType
{
    if (session && (sendType || returnType) &&
        (!sendType || ([sendType isEqual:NSStringPboardType] && nt_sel_get([session term], 0, 0, 0, 0))) &&
        (!returnType || [returnType isEqual:NSStringPboardType]))
        return self;
    return [super validRequestorForSendType:sendType returnType:returnType];
}

- (BOOL)writeSelectionToPasteboard:(NSPasteboard *)pb types:(NSArray *)types
{
    if (![types containsObject:NSStringPboardType]) return NO;
    return [self putSelectionOn:pb];
}

- (BOOL)readSelectionFromPasteboard:(NSPasteboard *)pb
{
    NSString *s;
    if (![[pb types] containsObject:NSStringPboardType]) return NO;
    s = [pb stringForType:NSStringPboardType];
    if (!s) return NO;
    [self pasteString:s];
    return YES;
}

/* --------------------------------------------------------- file drag in */

- (unsigned int)draggingEntered:(id <NSDraggingInfo>)sender
{
    unsigned int m = [sender draggingSourceOperationMask];
    if (![[[sender draggingPasteboard] types] containsObject:NSFilenamesPboardType])
        return NSDragOperationNone;
    if (m & NSDragOperationCopy) return NSDragOperationCopy;
    if (m & NSDragOperationGeneric) return NSDragOperationGeneric;
    if (m & NSDragOperationLink) return NSDragOperationLink;
    return NSDragOperationNone;
}

- (BOOL)prepareForDragOperation:(id <NSDraggingInfo>)sender
{
    return YES;
}

/* The names are a property list array; a tab-separated string is taken too. */
- (BOOL)performDragOperation:(id <NSDraggingInfo>)sender
{
    id names = [[sender draggingPasteboard] propertyListForType:NSFilenamesPboardType];
    if ([names isKindOfClass:[NSString class]]) names = [names componentsSeparatedByString:@"\t"];
    if (![names isKindOfClass:[NSArray class]] || ![names count]) return NO;
    [[self window] makeKeyAndOrderFront:nil];
    [self insertFilenames:names];
    return YES;
}

@end

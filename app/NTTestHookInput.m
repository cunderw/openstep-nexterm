/*
 * NTTestHookInput.m: test hook verbs for mouse, pasteboard, Services and file drop.
 *
 *   mouse down|up|drag|click BUTTON COL ROW [MODS] [CLICKS]
 *                    an NSEvent to the view at the centre of cell COL,ROW (0-based, view rows).
 *                    BUTTON 0 is left, 2 right (OPENSTEP has no middle button). MODS: shift,
 *                    ctrl, alt, joined with + (or -). CLICKS: the click count (default 1).
 *                    click is down then up.
 *   pboard TEXT      put TEXT on the test pasteboard (NeXTermTest) as NSStringPboardType
 *   expect-pboard TEXT   fail unless the test pasteboard holds TEXT
 *   wait-pboard TEXT SECS   wait until it does (a deadline fails)
 *   expect-enabled copy|paste|select-all yes|no   -validateMenuItem: of the Edit menu item
 *   copy, paste-pb, select-all   the actions of Command-C, Command-V and Command-A
 *   service-send [none]   the Services send path: validRequestorForSendType: NSStringPboardType
 *                    must give the view (with "none": must not), then
 *                    writeSelectionToPasteboard:types: writes to the test pasteboard
 *   service-return TEXT   the Services return path: TEXT on the NeXTermService pasteboard,
 *                    validRequestorForSendType:nil returnType: NSStringPboardType must give
 *                    the view, then readSelectionFromPasteboard:
 *   drop PATH...     a file drag that ends on the view: NSFilenamesPboardType on the
 *                    NeXTermDrop pasteboard, then draggingEntered:, prepareForDragOperation:
 *                    and performDragOperation:. Words split at spaces; write a space in a
 *                    path as \x20.
 * TEXT takes C escapes (NTTestUnescape).
 */
#import "NTTestHook.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* The NSDraggingInfo calls the view makes (no protocol conformance: the rest is unused). */
@interface NTFakeDrag : NSObject
{
    NSPasteboard *pb;
}
- (id)initWithPasteboard:(NSPasteboard *)p;
- (NSPasteboard *)draggingPasteboard;
- (unsigned int)draggingSourceOperationMask;
@end

@implementation NTFakeDrag
- (id)initWithPasteboard:(NSPasteboard *)p { [super init]; pb = [p retain]; return self; }
- (void)dealloc { [pb release]; [super dealloc]; }
- (NSPasteboard *)draggingPasteboard { return pb; }
- (unsigned int)draggingSourceOperationMask
{
    return NSDragOperationCopy | NSDragOperationLink | NSDragOperationGeneric;
}
@end

static NSString *textString(char *s)
{
    int n = NTTestUnescape(s);
    NSString *str = [[NSString alloc] initWithData:[NSData dataWithBytes:s length:n]
                                          encoding:NSUTF8StringEncoding];
    return [str autorelease];
}

/* str for a failure message: ASCII as is, \n, \xHH below 32, \uXXXX above 126.
   (No UTF-8 encode: the OPENSTEP encoder raises on a surrogate pair.) */
static void escaped(NSString *str, char *res, int size)
{
    int i, n = str ? [str length] : 0, o = 0;
    unichar c;

    if (!str) { strcpy(res, "(none)"); return; }
    for (i = 0; i < n && o < size - 8; i++) {
        c = [str characterAtIndex:i];
        if (c == '\n') { res[o++] = '\\'; res[o++] = 'n'; }
        else if (c < 32) o += sprintf(res + o, "\\x%02x", c);
        else if (c > 126) o += sprintf(res + o, "\\u%04X", c);
        else res[o++] = (char)c;
    }
    res[o] = 0;
}

@implementation NTTestHook (Input)

- (NSString *)pboardString:(NSPasteboard *)pb
{
    if (![[pb types] containsObject:NSStringPboardType]) return nil;
    return [pb stringForType:NSStringPboardType];
}

- (int)mouseVerb:(char *)rest
{
    NTTermView *v = [wc view];
    nt_term *t = [[wc session] term];
    char *kind = strtok(rest, " "), *b = strtok(0, " "), *c = strtok(0, " "), *r = strtok(0, " "), *w;
    int button, col, row, clicks = 1, type, down = 0, up = 0, drag = 0;
    unsigned int flags = 0;
    NSSize cell = [NTTermView cellSize];
    NSPoint p;
    NSEvent *ev;

    if (!kind || !b || !c || !r) { [self fail:"mouse needs down|up|drag|click BUTTON COL ROW"]; return NT_VERB_STOP; }
    while ((w = strtok(0, " "))) {
        if (w[0] >= '0' && w[0] <= '9') clicks = atoi(w);
        else {
            if (strstr(w, "shift")) flags |= NSShiftKeyMask;
            if (strstr(w, "ctrl")) flags |= NSControlKeyMask;
            if (strstr(w, "alt")) flags |= NSAlternateKeyMask;
        }
    }
    button = atoi(b);
    col = atoi(c);
    row = atoi(r);
    if (button != 0 && button != 2) { [self fail:"mouse: BUTTON is 0 (left) or 2 (right)"]; return NT_VERB_STOP; }
    if (col < 0 || col >= nt_cols(t) || row < 0 || row >= nt_rows(t)) {
        [self fail:"mouse: the cell is not on the screen"];
        return NT_VERB_STOP;
    }
    if (strcmp(kind, "down") == 0) down = 1;
    else if (strcmp(kind, "up") == 0) up = 1;
    else if (strcmp(kind, "drag") == 0) drag = 1;
    else if (strcmp(kind, "click") == 0) down = up = 1;
    else { [self fail:"mouse: down, up, drag or click"]; return NT_VERB_STOP; }

    p = NSMakePoint(col * cell.width + cell.width / 2, (nt_rows(t) - 1 - row) * cell.height + cell.height / 2);
    p = [v convertPoint:p toView:nil];
    if (down || drag) {
        type = drag ? (button ? NSRightMouseDragged : NSLeftMouseDragged)
                    : (button ? NSRightMouseDown : NSLeftMouseDown);
        ev = [NSEvent mouseEventWithType:type location:p modifierFlags:flags timestamp:NTNow()
            windowNumber:[[wc window] windowNumber] context:[NSDPSContext currentContext]
            eventNumber:0 clickCount:clicks pressure:1.0];
        if (drag) { if (button) [v rightMouseDragged:ev]; else [v mouseDragged:ev]; }
        else { if (button) [v rightMouseDown:ev]; else [v mouseDown:ev]; }
    }
    if (up) {
        ev = [NSEvent mouseEventWithType:(button ? NSRightMouseUp : NSLeftMouseUp) location:p
            modifierFlags:flags timestamp:NTNow() windowNumber:[[wc window] windowNumber]
            context:[NSDPSContext currentContext] eventNumber:0 clickCount:clicks pressure:0.0];
        if (button) [v rightMouseUp:ev]; else [v mouseUp:ev];
    }
    return NT_VERB_GO;
}

/* The Edit menu item of the main menu, validated by the view (the action must match). */
- (int)expectEnabled:(char *)rest
{
    char *what = strtok(rest, " "), *want = strtok(0, " "), msg[200];
    NSString *title;
    id edit, item;
    SEL a;
    BOOL on;

    if (!what || !want) { [self fail:"expect-enabled needs copy|paste|select-all yes|no"]; return NT_VERB_STOP; }
    if (strcmp(what, "copy") == 0) { a = @selector(copy:); title = @"Copy"; }
    else if (strcmp(what, "paste") == 0) { a = @selector(paste:); title = @"Paste"; }
    else if (strcmp(what, "select-all") == 0) { a = @selector(selectAll:); title = @"Select All"; }
    else { [self fail:"expect-enabled: copy, paste or select-all"]; return NT_VERB_STOP; }
    edit = [[[NSApp mainMenu] itemWithTitle:@"Edit"] target];   /* a submenu is its item's target */
    item = [edit isKindOfClass:[NSMenu class]] ? [edit itemWithTitle:title] : nil;
    if (!item || [item action] != a) { [self fail:"expect-enabled: no such Edit menu item with that action"]; return NT_VERB_STOP; }
    on = [[wc view] validateMenuItem:item];
    if (on != (strcmp(want, "yes") == 0)) {
        sprintf(msg, "the menu item %s is %s", what, on ? "enabled" : "disabled");
        [self fail:msg];
        return NT_VERB_STOP;
    }
    return NT_VERB_GO;
}

- (int)inputVerb:(const char *)verb rest:(char *)rest
{
    NTTermView *v = [wc view];
    NSPasteboard *pb = [v pasteboard];
    char msg[1200], got[500];

    if (strcmp(verb, "mouse") == 0) return [self mouseVerb:rest];
    if (strcmp(verb, "expect-enabled") == 0) return [self expectEnabled:rest];
    if (strcmp(verb, "copy") == 0) { [v copy:nil]; return NT_VERB_GO; }
    if (strcmp(verb, "paste-pb") == 0) { [v paste:nil]; return NT_VERB_GO; }
    if (strcmp(verb, "select-all") == 0) { [v selectAll:nil]; return NT_VERB_GO; }
    if (strcmp(verb, "pboard") == 0) {
        NSString *s = textString(rest);
        if (!s) { [self fail:"pboard: the text is not UTF-8"]; return NT_VERB_STOP; }
        [pb declareTypes:[NSArray arrayWithObject:NSStringPboardType] owner:nil];
        if (![pb setString:s forType:NSStringPboardType]) { [self fail:"pboard: setString failed"]; return NT_VERB_STOP; }
        return NT_VERB_GO;
    }
    if (strcmp(verb, "expect-pboard") == 0) {
        NSString *want = textString(rest), *have = [self pboardString:pb];
        if (!want || !have || ![have isEqual:want]) {
            escaped(have, got, sizeof(got));
            sprintf(msg, "the pasteboard holds \"%s\"", got);
            [self fail:msg];
            return NT_VERB_STOP;
        }
        return NT_VERB_GO;
    }
    if (strcmp(verb, "wait-pboard") == 0) {
        char *sp = strrchr(rest, ' ');
        double secs = sp ? atof(sp + 1) : 0;
        int n;
        if (!sp || secs <= 0) { [self fail:"wait-pboard needs TEXT SECS"]; return NT_VERB_STOP; }
        n = sp - rest;
        if (n > (int)sizeof(waitText) - 1) n = sizeof(waitText) - 1;
        memcpy(waitText, rest, n);
        waitText[n] = 0;
        NTTestUnescape(waitText);
        deadline = verbStart + secs;
        state = W_PBOARD;
        [self check];
        return finished ? NT_VERB_STOP : NT_VERB_GO;
    }
    if (strcmp(verb, "service-send") == 0) {
        BOOL none = strcmp(rest, "none") == 0;
        id r = [v validRequestorForSendType:NSStringPboardType returnType:nil];
        if (none) {
            if (r == v) { [self fail:"service-send none: the view takes a string send"]; return NT_VERB_STOP; }
            return NT_VERB_GO;
        }
        if (r != v) { [self fail:"service-send: the view is not the requestor for a string send"]; return NT_VERB_STOP; }
        if (![r writeSelectionToPasteboard:pb types:[NSArray arrayWithObject:NSStringPboardType]]) {
            [self fail:"service-send: writeSelectionToPasteboard:types: gave NO"];
            return NT_VERB_STOP;
        }
        return NT_VERB_GO;
    }
    if (strcmp(verb, "service-return") == 0) {
        NSPasteboard *sp = [NSPasteboard pasteboardWithName:@"NeXTermService"];
        NSString *s = textString(rest);
        id r = [v validRequestorForSendType:nil returnType:NSStringPboardType];
        if (r != v) { [self fail:"service-return: the view is not the requestor for a string return"]; return NT_VERB_STOP; }
        [sp declareTypes:[NSArray arrayWithObject:NSStringPboardType] owner:nil];
        [sp setString:s forType:NSStringPboardType];
        if (![r readSelectionFromPasteboard:sp]) { [self fail:"service-return: readSelectionFromPasteboard: gave NO"]; return NT_VERB_STOP; }
        return NT_VERB_GO;
    }
    if (strcmp(verb, "drop") == 0) {
        NSPasteboard *dp = [NSPasteboard pasteboardWithName:@"NeXTermDrop"];
        NSMutableArray *names = [NSMutableArray array];
        NTFakeDrag *info;
        char *w;
        BOOL ok;
        for (w = strtok(rest, " "); w; w = strtok(0, " ")) {
            NSString *s = textString(w);
            if (s) [names addObject:s];
        }
        if (![names count]) { [self fail:"drop needs PATH..."]; return NT_VERB_STOP; }
        [dp declareTypes:[NSArray arrayWithObject:NSFilenamesPboardType] owner:nil];
        [dp setPropertyList:names forType:NSFilenamesPboardType];
        info = [[NTFakeDrag alloc] initWithPasteboard:dp];
        ok = [v draggingEntered:(id)info] != NSDragOperationNone;
        if (!ok) strcpy(msg, "drop: draggingEntered: gave NSDragOperationNone");
        else if (!(ok = [v prepareForDragOperation:(id)info])) strcpy(msg, "drop: prepareForDragOperation: gave NO");
        else if (!(ok = [v performDragOperation:(id)info])) strcpy(msg, "drop: performDragOperation: gave NO");
        [info release];
        if (!ok) { [self fail:msg]; return NT_VERB_STOP; }
        return NT_VERB_GO;
    }
    return NT_VERB_NOTMINE;
}

- (BOOL)pboardWaitDone
{
    NSString *want = [[[NSString alloc] initWithData:[NSData dataWithBytes:waitText length:strlen(waitText)]
                                            encoding:NSUTF8StringEncoding] autorelease];
    NSString *have = [self pboardString:[[wc view] pasteboard]];
    return want && have && [have isEqual:want];
}

@end

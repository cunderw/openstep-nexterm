/*
 * NTTestHookTabs.m: test hook verbs for tabs and windows (M3.1).
 *
 *   newtab, next-tab, prev-tab
 *                    the menu actions newTab:, selectNextTab:, selectPreviousTab: through
 *                    [NSApp sendAction:to:nil from:nil] (the key window's responder chain).
 *                    Each fails unless the hook's window changed: one more tab, or another
 *                    active tab (when it has two or more tabs).
 *   tab-click N [close]
 *                    a left mouse down and up at the centre of tab N of the hook's window, or
 *                    of its close box, through -[NSWindow sendEvent:]. When that changes
 *                    nothing, it hit-tests the content view at the point and calls mouseDown:
 *                    and mouseUp: of the hit view, which must be the bar (the log names the
 *                    path). Fails when the bar is not shown or tab N does not exist, and
 *                    unless the click changed the window (another active tab, or one tab less).
 *                    tab-click N (no close) on the active tab fails: it could change nothing.
 *   newwindow        the menu action newWindow: (the app delegate). Fails unless the app has
 *                    one more window; the new window becomes the hook's window.
 * M3.3: newtab and newwindow do not fail when nothing was made and an alert came during the
 * verb (no free pty; expect-alert checks its text). "tab-click N close" does not fail when a
 * confirm answered no (the tab stays); it then does not try the hitTest path.
 *   window N         make window N (the app delegate's list) key, and the hook's window.
 *   expect-bar-drawn (M3.3) fail unless the tab bar as drawn in the window now is the bar that
 *                    -[NTTabBar drawRect:] draws from the model: it reads the bar's pixels back
 *                    from the window, draws the bar, reads them again and compares. A label that
 *                    changed without a bar redraw (the stale label) fails. The log gives each
 *                    tab's label. Fails when the bar is not shown.
 * Each verb logs the window frame (screen, bottom-left origin) and the top edge, so a log
 * shows that the bar keeps the top edge and that a new window cascades.
 */
#import "NTTestHook.h"
#import "NTAppDelegate.h"
#import "NTTabBar.h"
#import "NTPaneTree.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static NTTabBar *barOf(NTWindowController *c)
{
    NSArray *a = [[[c window] contentView] subviews];
    int i;
    for (i = 0; i < (int)[a count]; i++)
        if ([[a objectAtIndex:i] isKindOfClass:[NTTabBar class]]) return [a objectAtIndex:i];
    return nil;
}

@implementation NTTestHook (Tabs)

- (void)logWindow:(const char *)what
{
    NSArray *a = [[NSApp delegate] controllers];
    NSRect f = [[wc window] frame];
    char msg[300];

    sprintf(msg, "%s: window %d of %d frame %d %d %d %d top %d key %s tabs %d active %d", what,
        (int)[a indexOfObjectIdenticalTo:wc], (int)[a count], (int)f.origin.x, (int)f.origin.y,
        (int)f.size.width, (int)f.size.height, (int)NSMaxY(f), [[wc window] isKeyWindow] ? "yes" : "no",
        [wc tabCount], [wc activeTabIndex]);
    [self log:msg];
}

/* newtab, next-tab, prev-tab: the menu path. */
- (int)tabAction:(SEL)sel verb:(const char *)verb
{
    int tabs = [wc tabCount], act = [wc activeTabIndex], alerts = alertSerial;
    char msg[200];

    if (![NSApp sendAction:sel to:nil from:nil]) {
        sprintf(msg, "%s: no responder took the action", verb);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    [self logWindow:verb];
    if (sel == @selector(newTab:) && [wc tabCount] == tabs && alertSerial != alerts) {
        sprintf(msg, "%s: no new tab; an alert came: \"%.120s\"", verb, lastAlert);
        [self log:msg];
        return NT_VERB_GO;
    }
    if (sel == @selector(newTab:) && [wc tabCount] != tabs + 1) {
        sprintf(msg, "%s: the hook's window has %d tabs, not %d (is it the key window?)", verb, [wc tabCount], tabs + 1);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    if (sel != @selector(newTab:) && tabs >= 2 && [wc activeTabIndex] == act) {
        sprintf(msg, "%s: the active tab is still %d", verb, act);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    return NT_VERB_GO;
}

- (NSEvent *)mouse:(NSEventType)type at:(NSPoint)p
{
    return [NSEvent mouseEventWithType:type location:p modifierFlags:0 timestamp:NTNow()
        windowNumber:[[wc window] windowNumber] context:[NSDPSContext currentContext]
        eventNumber:0 clickCount:1 pressure:(type == NSLeftMouseDown ? 1.0 : 0.0)];
}

- (int)tabClick:(char *)rest
{
    char *num = strtok(rest, " "), *part = strtok(0, " "), msg[200];
    NTTabBar *bar = barOf(wc);
    int n, tabs = [wc tabCount], act = [wc activeTabIndex], serial;
    BOOL close = part && strcmp(part, "close") == 0, done;
    NSRect r;
    NSPoint p;
    NSEvent *down, *up;
    const char *how = "sendEvent";

    if (!num || (part && !close)) { [self fail:"tab-click needs N [close]"]; return NT_VERB_STOP; }
    n = atoi(num);
    if (!bar) { [self fail:"tab-click: the tab bar is not shown"]; return NT_VERB_STOP; }
    if (n < 0 || n >= tabs) { [self fail:"tab-click: no such tab"]; return NT_VERB_STOP; }
    /* A click on the active tab changes nothing: the check below could not fail. */
    if (!close && n == act) {
        sprintf(msg, "tab-click %d: tab %d is already the active tab", n, n);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    r = close ? [bar closeRectOfTab:n] : [bar rectOfTab:n];
    p = [bar convertPoint:NSMakePoint(NSMidX(r), NSMidY(r)) toView:nil];
    down = [self mouse:NSLeftMouseDown at:p];
    up = [self mouse:NSLeftMouseUp at:p];
    serial = confirmSerial;
    [[wc window] sendEvent:down];
    [[wc window] sendEvent:up];
    done = close ? [wc tabCount] == tabs - 1 : [wc activeTabIndex] == n;
    if (!done && close && confirmSerial != serial && !lastConfirmAnswer) {
        /* The click arrived (a confirm came) and the answer was no: the tab stays. */
        sprintf(msg, "tab-click %d close: cancelled by the confirm; tabs %d", n, [wc tabCount]);
        [self log:msg];
        return NT_VERB_GO;
    }
    if (!done) {
        /* sendEvent: did not deliver: hit-test the content view and call the hit view. */
        NSView *hit = [[[wc window] contentView] hitTest:p];
        how = "hitTest";
        if (hit != (NSView *)bar) {
            sprintf(msg, "tab-click %d: sendEvent changed nothing, and hitTest at %d,%d gives %s, not the bar", n,
                (int)p.x, (int)p.y, hit ? [NSStringFromClass([hit class]) cString] : "nil");
            [self fail:msg];
            return NT_VERB_STOP;
        }
        [bar mouseDown:down];
        [bar mouseUp:up];
        done = close ? [wc tabCount] == tabs - 1 : [wc activeTabIndex] == n;
        if (!done && close && confirmSerial != serial && !lastConfirmAnswer) {
            sprintf(msg, "tab-click %d close: hitTest; cancelled by the confirm; tabs %d", n, [wc tabCount]);
            [self log:msg];
            return NT_VERB_GO;
        }
    }
    sprintf(msg, "tab-click %d%s: %s at %d,%d (window), tabs %d to %d, active %d to %d", n,
        close ? " close" : "", how, (int)p.x, (int)p.y, tabs, [wc tabCount], act, [wc activeTabIndex]);
    [self log:msg];
    [self logWindow:"tab-click"];
    if (!done) {
        sprintf(msg, "tab-click %d%s: the window did not change (tabs %d, active %d)", n, close ? " close" : "",
            [wc tabCount], [wc activeTabIndex]);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    return NT_VERB_GO;
}

- (int)newWindowVerb
{
    NSArray *a = [[NSApp delegate] controllers];
    int before = [a count], alerts = alertSerial;
    char msg[200];

    if (![NSApp sendAction:@selector(newWindow:) to:nil from:nil]) {
        [self fail:"newwindow: no responder took the action"];
        return NT_VERB_STOP;
    }
    a = [[NSApp delegate] controllers];
    if ((int)[a count] == before && alertSerial != alerts) {
        sprintf(msg, "newwindow: no new window; an alert came: \"%.120s\"", lastAlert);
        [self log:msg];
        return NT_VERB_GO;
    }
    if ((int)[a count] != before + 1) {
        sprintf(msg, "newwindow: the app has %d windows, not %d", (int)[a count], before + 1);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    [self setController:[a lastObject]];
    [self logWindow:"newwindow"];
    return NT_VERB_GO;
}

- (int)windowVerb:(char *)rest
{
    NSArray *a = [[NSApp delegate] controllers];
    int n = atoi(rest);

    if (!rest[0] || n < 0 || n >= (int)[a count]) { [self fail:"window: no such window"]; return NT_VERB_STOP; }
    [self setController:[a objectAtIndex:n]];
    [[wc window] makeKeyAndOrderFront:nil];
    [self logWindow:"window"];
    return NT_VERB_GO;
}

/* The pixels of the bar as the window holds them now (a planar bitmap has one plane for each
   sample). Returns the bytes of every plane, or nil. */
static NSData *barPixels(NTTabBar *bar, int *bpp)
{
    NSBitmapImageRep *bm;
    NSMutableData *d;
    unsigned char *planes[5];
    int p, np, n;

    [bar lockFocus];
    bm = [[NSBitmapImageRep alloc] initWithFocusedViewRect:[bar bounds]];
    [bar unlockFocus];
    if (!bm) return nil;
    np = [bm isPlanar] ? [bm numberOfPlanes] : 1;
    *bpp = [bm isPlanar] ? [bm bitsPerSample] : [bm bitsPerPixel];
    if (np < 1 || np > 5 || *bpp < 1) { [bm release]; return nil; }
    [bm getBitmapDataPlanes:planes];
    n = [bm bytesPerRow] * [bm pixelsHigh];
    d = [NSMutableData data];
    for (p = 0; p < np; p++) [d appendBytes:planes[p] length:n];
    [bm release];
    return d;
}

- (int)expectBarDrawn
{
    NTTabBar *bar = barOf(wc);
    NSData *was, *now;
    const unsigned char *a, *b;
    char msg[700];
    int i, n, bpp = 0, bpp2 = 0, diff = 0, first = -1, last = -1, len;

    if (!bar) { [self fail:"expect-bar-drawn: the tab bar is not shown"]; return NT_VERB_STOP; }
    was = barPixels(bar, &bpp);
    [bar display];
    [[wc window] flushWindow];
    now = barPixels(bar, &bpp2);
    if (!was || !now || [was length] != [now length] || bpp != bpp2) {
        [self fail:"expect-bar-drawn: cannot read the bar's pixels back"];
        return NT_VERB_STOP;
    }
    a = [was bytes];
    b = [now bytes];
    n = [was length];
    for (i = 0; i < n; i++)
        if (a[i] != b[i]) { diff++; if (first < 0) first = i; last = i; }
    len = sprintf(msg, "expect-bar-drawn: %d of %d bytes differ (%d bits a pixel); labels:", diff, n, bpp);
    for (i = 0; i < [wc tabCount] && len < 600; i++)
        len += sprintf(msg + len, " %d%s \"%.40s\"", i, i == [wc activeTabIndex] ? "*" : "",
            [[wc treeAtIndex:i] label]);
    if (diff) {
        sprintf(msg + len, "; the drawn bar is stale (bytes %d to %d)", first, last);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    [self log:msg];
    return NT_VERB_GO;
}

- (int)tabsVerb:(const char *)verb rest:(char *)rest
{
    if (strcmp(verb, "expect-bar-drawn") == 0) return [self expectBarDrawn];
    if (strcmp(verb, "newtab") == 0) return [self tabAction:@selector(newTab:) verb:verb];
    if (strcmp(verb, "next-tab") == 0) return [self tabAction:@selector(selectNextTab:) verb:verb];
    if (strcmp(verb, "prev-tab") == 0) return [self tabAction:@selector(selectPreviousTab:) verb:verb];
    if (strcmp(verb, "tab-click") == 0) {
        char tmp[64];
        strncpy(tmp, rest, 63);
        tmp[63] = 0;
        return [self tabClick:tmp];
    }
    if (strcmp(verb, "newwindow") == 0) return [self newWindowVerb];
    if (strcmp(verb, "window") == 0) return [self windowVerb:rest];
    return NT_VERB_NOTMINE;
}

@end

/*
 * NTTestHookPanes.m: test hook verbs for split panes (M3.2).
 *
 *   split v|h          the menu action (Command-k: v, side by side; Command-K: h, stacked)
 *                      through [NSApp sendAction:to:nil from:nil]. A split that the app
 *                      refuses (a pane too small, no pty) does not fail: the log says so.
 *   next-pane, prev-pane   the actions of Command-] and Command-[
 *   close-pane         the action of Command-w (Close): the active pane, then the tab, then
 *                      the window
 *   pane-click ID COL ROW
 *                      a left mouse down and up at the centre of cell COL,ROW (view rows) of
 *                      pane ID (P1, P2, ...), posted with [NSApp postEvent:atStart:NO], so
 *                      the window routes them as a real click (hit test, first responder,
 *                      mouseDown:). Then the hook waits 0.3 s for the events to run.
 *                      Not after the window frame changed (the resize verb, or the tab bar
 *                      that came with a second tab): after [window setContentSize:] or
 *                      -setFrame:display:, a synthetic mouse down (posted or through
 *                      -sendEvent:) does not reach the view under the point on OPENSTEP 4.2,
 *                      although -hitTest: gives that view (measured in M3.2 and M3.3; where the
 *                      event goes is not known). A real click then still works. Use next-pane
 *                      and prev-pane.
 *   set-divider ID FRACTION
 *                      put the divider of the split whose first child is pane ID at FRACTION
 *                      (0..1) of the room, snapped to whole cells as a divider drag is
 * Each acts on the hook's window. A failed action (no responder took it) fails the test.
 */
#import "NTTestHook.h"
#import "NTPane.h"
#import "NTPaneTree.h"
#import <AppKit/dpsclient.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CLICK_WAIT 0.3

/* P<n> or <n>: the pane id; 0 when it is not one. */
static int paneNumber(const char *s)
{
    if (*s == 'P') s++;
    return (*s >= '1' && *s <= '9') ? atoi(s) : 0;
}

@implementation NTTestHook (Panes)

- (int)sendPaneAction:(SEL)a name:(const char *)name
{
    char msg[200];
    int before = [[wc activeTree] paneCount];

    if (![NSApp sendAction:a to:nil from:nil]) {
        sprintf(msg, "%s: no responder took the action", name);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    sprintf(msg, "%s: panes %d, then %d; active P%d", name, before,
        wc ? [[wc activeTree] paneCount] : 0, wc ? [[wc activePane] paneId] : 0);
    [self log:msg];
    return NT_VERB_GO;
}

- (NTPane *)paneArg:(const char *)s verb:(const char *)verb
{
    char msg[200];
    NTPane *p = paneNumber(s) ? [wc paneWithId:paneNumber(s)] : nil;
    if (!p) {
        sprintf(msg, "%s: no pane %.20s in the hook's window", verb, s);
        [self fail:msg];
    }
    return p;
}

- (int)paneClick:(char *)rest
{
    char idArg[32], msg[300];
    int col, row, i;
    NTPane *p;
    NSSize cell;
    NSPoint pt;
    NSEvent *ev;
    double ts;

    if (sscanf(rest, "%31s %d %d", idArg, &col, &row) != 3) {
        [self fail:"pane-click needs ID COL ROW"];
        return NT_VERB_STOP;
    }
    if (!(p = [self paneArg:idArg verb:"pane-click"])) return NT_VERB_STOP;
    if (col < 0 || col >= [p cols] || row < 0 || row >= [p rows]) {
        [self fail:"pane-click: the cell is not in the pane"];
        return NT_VERB_STOP;
    }
    cell = [[p view] cellSize];
    pt = NSMakePoint(col * cell.width + cell.width / 2, ([p rows] - 1 - row) * cell.height + cell.height / 2);
    pt = [[p view] convertPoint:pt toView:nil];
    /* Each event gets its own timestamp: -takeActivatingClick: compares it. */
    ts = NTNow();
    for (i = 0; i < 2; i++) {
        int type = i ? NSLeftMouseUp : NSLeftMouseDown;
        float pressure = i ? 0.0 : 1.0;
        ev = [NSEvent mouseEventWithType:type location:pt
            modifierFlags:0 timestamp:ts + i * 0.001 windowNumber:[[wc window] windowNumber]
            context:[NSDPSContext currentContext] eventNumber:0 clickCount:1 pressure:pressure];
        [NSApp postEvent:ev atStart:NO];
    }
    sprintf(msg, "pane-click P%d cell %d,%d at window %.1f,%.1f", [p paneId], col, row, pt.x, pt.y);
    [self log:msg];
    deadline = verbStart + CLICK_WAIT;
    state = W_PAUSE;
    return NT_VERB_GO;
}

- (int)setDivider:(char *)rest
{
    char idArg[32], msg[200];
    float f;
    NTPane *p;

    if (sscanf(rest, "%31s %f", idArg, &f) != 2 || f < 0 || f > 1) {
        [self fail:"set-divider needs ID FRACTION (0..1)"];
        return NT_VERB_STOP;
    }
    if (!(p = [self paneArg:idArg verb:"set-divider"])) return NT_VERB_STOP;
    if (![[wc activeTree] setDividerOfPane:p fraction:f]) {
        sprintf(msg, "set-divider: P%d is not the first child of a split in the active tab", [p paneId]);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    sprintf(msg, "set-divider P%d %.3f: P%d is %dx%d", [p paneId], f, [p paneId], [p cols], [p rows]);
    [self log:msg];
    return NT_VERB_GO;
}

- (int)panesVerb:(const char *)verb rest:(char *)rest
{
    if (strcmp(verb, "split") == 0) {
        if (strcmp(rest, "v") == 0) return [self sendPaneAction:@selector(splitVertically:) name:"split v"];
        if (strcmp(rest, "h") == 0) return [self sendPaneAction:@selector(splitHorizontally:) name:"split h"];
        [self fail:"split needs v or h"];
        return NT_VERB_STOP;
    }
    if (strcmp(verb, "next-pane") == 0) return [self sendPaneAction:@selector(selectNextPane:) name:"next-pane"];
    if (strcmp(verb, "prev-pane") == 0) return [self sendPaneAction:@selector(selectPreviousPane:) name:"prev-pane"];
    if (strcmp(verb, "close-pane") == 0) return [self sendPaneAction:@selector(closeActive:) name:"close-pane"];
    if (strcmp(verb, "pane-click") == 0) return [self paneClick:rest];
    if (strcmp(verb, "set-divider") == 0) return [self setDivider:rest];
    return NT_VERB_NOTMINE;
}

@end

/*
 * NTTestHookApply.m: test hook verbs for the live apply of profiles (M4.3).
 *
 *   newtab-profile NAME  Shell > New Tab with Profile > NAME: the real submenu item (the app
 *                        rebuilds the submenu on a profile change), its action sent as the menu
 *                        sends it. Fails unless the hook's window gets one more tab.
 *   expect-profile-menu NAME...
 *                        fail unless the titles of Shell > New Tab with Profile, in order and
 *                        joined by one space, are exactly NAME... (the rest of the line)
 *   expect-bells BEEPS FLASHES
 *                        fail unless the hook's window has counted exactly BEEPS NSBeep() calls
 *                        and FLASHES visual bells for the bells of its panes (Bell beep, flash)
 *   expect-history COUNT LIMIT [ID]
 *                        fail unless pane ID (default: the active pane) has COUNT lines in its
 *                        scrollback and the core's scrollback length (nt_history_limit) is LIMIT
 *   expect-rgb ID ROW C0 C1 RRGGBB
 *                        fail unless every pixel of cells C0..C1 of view row ROW of pane ID ("-":
 *                        the active pane), as the window holds them now, is RRGGBB (to RGB_SLACK
 *                        a channel: test/FONTS.txt P1 reads RGB back exact after a colour draw)
 *   expect-margin ID RRGGBB
 *                        the same for the margin of pane ID: the pixels right of its cells (left of
 *                        the scroller) and below them. Fails when the pane has no margin.
 * The pixel verbs read the window as it is. They do not display the pane first, so a pane
 * that did not draw again after a change shows its old pixels.
 */
#import "NTTestHook.h"
#import "NTPane.h"
#import "NTPaneTree.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define RGB_SLACK 2

/* Pixel (x, y) of one plane of bitmap data, bpp bits (at most 32). */
static unsigned long applyPixelAt(const unsigned char *d, int bpr, int bpp, int x, int y)
{
    unsigned long v = 0, bit = (unsigned long)y * bpr * 8 + (unsigned long)x * bpp;
    int i;
    for (i = 0; i < bpp; i++, bit++) v = (v << 1) | ((d[bit >> 3] >> (7 - (bit & 7))) & 1);
    return v;
}

static int nearRGB(unsigned int a, unsigned int b)
{
    return abs((int)((a >> 16) & 255) - (int)((b >> 16) & 255)) <= RGB_SLACK &&
           abs((int)((a >> 8) & 255) - (int)((b >> 8) & 255)) <= RGB_SLACK &&
           abs((int)(a & 255) - (int)(b & 255)) <= RGB_SLACK;
}

/* Read rect r (coordinates of view v, in a visible window): every pixel must be the first
   pixel, and the first pixel must be rgb. 0 when it is, else -1. msg gets the result. */
static int readRect(NSView *v, NSRect r, unsigned int rgb, char *msg)
{
    NSBitmapImageRep *bm;
    NSColor *c;
    unsigned char *planes[5];
    unsigned long first[5];
    int w, h, bpp, bpr, x, y, p, np, bad = 0;
    unsigned int got;

    [v lockFocus];
    bm = [[NSBitmapImageRep alloc] initWithFocusedViewRect:r];
    c = NSReadPixel(NSMakePoint(r.origin.x + 0.5, r.origin.y + 0.5));
    [v unlockFocus];
    c = [c colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
    np = bm ? ([bm isPlanar] ? [bm numberOfPlanes] : 1) : 0;
    bpp = bm ? ([bm isPlanar] ? [bm bitsPerSample] : [bm bitsPerPixel]) : 0;
    if (!bm || !c || np < 1 || np > 5 || bpp < 1 || bpp > 32) {
        sprintf(msg, "cannot read the pixels back (bitmap %s, %d planes, %d bits, colour %s)",
                bm ? "ok" : "nil", np, bpp, c ? "ok" : "nil");
        [bm release];
        return -1;
    }
    [bm getBitmapDataPlanes:planes];
    w = [bm pixelsWide];
    h = [bm pixelsHigh];
    bpr = [bm bytesPerRow];
    for (p = 0; p < np; p++) first[p] = applyPixelAt(planes[p], bpr, bpp, 0, 0);
    for (y = 0; y < h; y++)
        for (x = 0; x < w; x++)
            for (p = 0; p < np; p++)
                if (applyPixelAt(planes[p], bpr, bpp, x, y) != first[p]) { bad++; break; }
    [bm release];
    got = ((unsigned int)([c redComponent] * 255 + 0.5) << 16) | ((unsigned int)([c greenComponent] * 255 + 0.5) << 8) |
          (unsigned int)([c blueComponent] * 255 + 0.5);
    if (bad || !nearRGB(got, rgb)) {
        sprintf(msg, "%dx%d at %d,%d: %d of %d pixels differ from the first; first pixel #%06X, expected #%06X "
                "(%d planes of %d bits)", (int)r.size.width, (int)r.size.height, (int)r.origin.x, (int)r.origin.y,
                bad, w * h, got, rgb, np, bpp);
        return -1;
    }
    sprintf(msg, "%dx%d at %d,%d: all #%06X (%d planes of %d bits)", w, h, (int)r.origin.x, (int)r.origin.y,
            got, np, bpp);
    return 0;
}

@implementation NTTestHook (Apply)

/* Pane "P<n>", "<n>" or "-" (the active pane) of the hook's window; nil when none. */
- (NTPane *)applyPane:(const char *)s
{
    int n;
    if (strcmp(s, "-") == 0) return [wc activePane];
    n = atoi(s[0] == 'P' ? s + 1 : s);
    return n > 0 ? [wc paneWithId:n] : nil;
}

- (int)expectRGB:(char *)rest
{
    char id[32], msg[500], res[400];
    int row, c0, c1;
    unsigned int rgb;
    NTPane *p;
    NTTermView *v;
    nt_term *t;
    NSSize cell;
    NSRect r;

    if (sscanf(rest, "%31s %d %d %d %x", id, &row, &c0, &c1, &rgb) != 5) {
        [self fail:"expect-rgb needs ID ROW C0 C1 RRGGBB"];
        return NT_VERB_STOP;
    }
    if (!(p = [self applyPane:id])) { [self fail:"expect-rgb: no such pane in the hook's window"]; return NT_VERB_STOP; }
    v = [p view];
    t = [[p session] term];
    if (![v window] || ![[v window] isVisible]) { [self fail:"expect-rgb: the pane is not on screen"]; return NT_VERB_STOP; }
    if (row < 0 || row >= nt_rows(t) || c0 < 0 || c1 < c0 || c1 >= nt_cols(t)) {
        [self fail:"expect-rgb: cells out of range"];
        return NT_VERB_STOP;
    }
    /* No frame first: a frame draws every dirty row and the row of a moved or reshaped cursor,
       and so would hide a change that did not draw itself (cursordraw). Wait for output first. */
    cell = [v cellSize];
    r = NSMakeRect(c0 * cell.width, (nt_rows(t) - 1 - row) * cell.height, (c1 - c0 + 1) * cell.width, cell.height);
    sprintf(msg, "expect-rgb P%d row %d cells %d-%d: ", [p paneId], row, c0, c1);
    if (readRect(v, r, rgb, res) < 0) {
        strcat(msg, res);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    strcat(msg, res);
    [self log:msg];
    return NT_VERB_GO;
}

- (int)expectMargin:(char *)rest
{
    char id[32], msg[500], res[400];
    unsigned int rgb;
    NTPane *p;
    NSRect b, v, m[2];
    float sw = [NSScroller scrollerWidth];
    int i, n = 0;

    if (sscanf(rest, "%31s %x", id, &rgb) != 2) { [self fail:"expect-margin needs ID RRGGBB"]; return NT_VERB_STOP; }
    if (!(p = [self applyPane:id])) { [self fail:"expect-margin: no such pane in the hook's window"]; return NT_VERB_STOP; }
    if (![p window] || ![[p window] isVisible]) { [self fail:"expect-margin: the pane is not on screen"]; return NT_VERB_STOP; }
    b = [p bounds];
    v = [[p view] frame];
    /* right of the cells (left of the scroller), then below the cells */
    if (b.size.width - sw - NSMaxX(v) >= 1) m[n++] = NSMakeRect(NSMaxX(v), 0, b.size.width - sw - NSMaxX(v), b.size.height);
    if (v.origin.y >= 1) m[n++] = NSMakeRect(0, 0, NSMaxX(v), v.origin.y);
    if (n == 0) {
        sprintf(msg, "expect-margin P%d: the pane has no margin (cells %dx%d in %dx%d)", [p paneId],
                (int)v.size.width, (int)v.size.height, (int)b.size.width, (int)b.size.height);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    for (i = 0; i < n; i++) {
        int bad = readRect(p, m[i], rgb, res) < 0;
        sprintf(msg, "expect-margin P%d: %.400s", [p paneId], res);
        if (bad) { [self fail:msg]; return NT_VERB_STOP; }
        [self log:msg];
    }
    return NT_VERB_GO;
}

/* Shell > New Tab with Profile > NAME, through the menu objects. */
- (int)newTabProfile:(char *)rest
{
    id shell, sub, item;
    int tabs = [wc tabCount];
    char msg[300];

    while (*rest == ' ') rest++;
    if (!rest[0]) { [self fail:"newtab-profile needs NAME"]; return NT_VERB_STOP; }
    shell = [[NSApp mainMenu] itemWithTitle:@"Shell"];
    sub = shell && [shell hasSubmenu] ? [[shell target] itemWithTitle:@"New Tab with Profile"] : nil;
    item = sub && [sub hasSubmenu] ? [[sub target] itemWithTitle:[NSString stringWithCString:rest]] : nil;
    if (!item) {
        sprintf(msg, "newtab-profile: Shell > New Tab with Profile has no item \"%.200s\"", rest);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    if (![NSApp sendAction:[item action] to:[item target] from:item]) {
        [self fail:"newtab-profile: no responder took the action"];
        return NT_VERB_STOP;
    }
    if ([wc tabCount] != tabs + 1) {
        sprintf(msg, "newtab-profile %.200s: the hook's window has %d tabs, not %d", rest, [wc tabCount], tabs + 1);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    sprintf(msg, "newtab-profile %.200s: tabs %d, active %d, pane P%d", rest, [wc tabCount], [wc activeTabIndex],
            [[wc activePane] paneId]);
    [self log:msg];
    return NT_VERB_GO;
}

- (int)expectProfileMenu:(char *)rest
{
    id shell, sub, menu;
    NSArray *items;
    char got[400], msg[900];
    int i, n = 0;

    while (*rest == ' ') rest++;
    shell = [[NSApp mainMenu] itemWithTitle:@"Shell"];
    sub = shell && [shell hasSubmenu] ? [[shell target] itemWithTitle:@"New Tab with Profile"] : nil;
    menu = sub && [sub hasSubmenu] ? [sub target] : nil;
    if (!menu) { [self fail:"expect-profile-menu: no Shell > New Tab with Profile submenu"]; return NT_VERB_STOP; }
    got[0] = 0;
    items = [menu itemArray];
    for (i = 0; i < (int)[items count]; i++) {
        const char *t = [[(id <NSMenuItem>)[items objectAtIndex:i] title] cString];
        if ((int)(n + strlen(t) + 2) >= (int)sizeof(got)) break;
        if (n) got[n++] = ' ';
        strcpy(got + n, t);
        n += strlen(t);
    }
    sprintf(msg, "expect-profile-menu: \"%.390s\" (expected \"%.390s\")", got, rest);
    if (strcmp(got, rest) != 0) { [self fail:msg]; return NT_VERB_STOP; }
    [self log:msg];
    return NT_VERB_GO;
}

- (int)applyVerb:(const char *)verb rest:(char *)rest
{
    char msg[300];

    if (strcmp(verb, "expect-profile-menu") == 0) return [self expectProfileMenu:rest];
    if (strcmp(verb, "newtab-profile") == 0) return [self newTabProfile:rest];
    if (strcmp(verb, "expect-bells") == 0) {
        int b, f;
        if (sscanf(rest, "%d %d", &b, &f) != 2) { [self fail:"expect-bells needs BEEPS FLASHES"]; return NT_VERB_STOP; }
        sprintf(msg, "bells: beeps %d, flashes %d (expected %d, %d)", [wc beepCount], [wc flashCount], b, f);
        if (b != [wc beepCount] || f != [wc flashCount]) { [self fail:msg]; return NT_VERB_STOP; }
        [self log:msg];
        return NT_VERB_GO;
    }
    if (strcmp(verb, "expect-history") == 0) {
        char id[32];
        int count, limit, n;
        NTPane *p;
        nt_term *t;
        strcpy(id, "-");
        n = sscanf(rest, "%d %d %31s", &count, &limit, id);
        if (n < 2) { [self fail:"expect-history needs COUNT LIMIT [ID]"]; return NT_VERB_STOP; }
        if (!(p = [self applyPane:id])) { [self fail:"expect-history: no such pane in the hook's window"]; return NT_VERB_STOP; }
        t = [[p session] term];
        sprintf(msg, "history P%d: count %d limit %d (expected %d, %d)", [p paneId], nt_history_count(t),
                nt_history_limit(t), count, limit);
        if (count != nt_history_count(t) || limit != nt_history_limit(t)) { [self fail:msg]; return NT_VERB_STOP; }
        [self log:msg];
        return NT_VERB_GO;
    }
    if (strcmp(verb, "expect-rgb") == 0) return [self expectRGB:rest];
    if (strcmp(verb, "expect-margin") == 0) return [self expectMargin:rest];
    return NT_VERB_NOTMINE;
}

@end

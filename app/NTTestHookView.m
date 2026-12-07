/*
 * NTTestHookView.m: test hook verbs for the scrollback view (M2.4).
 *
 *   press NAME [MODS]      a keyDown: event through -[NSWindow sendEvent:] to the first
 *                          responder. Command keys do not reach the menu key equivalents.
 *                          (The key verb writes nt_key bytes and does not pass the view.)
 *                          NAME: a character, space, return, tab, escape, backspace, enter,
 *                          up, down, left, right, home, end, pgup, pgdn, insert, delete.
 *                          MODS: shift, ctrl, alt, cmd, joined in one word (shift+ctrl).
 *   scroller PART          the scroller's action with PART: up, down (one line),
 *                          pageup, pagedown (one page), or a knob FRACTION from 0 (the
 *                          oldest line at the top) to 1 (the live screen)
 *   expect-scroller V P    fail unless the scroller shows value V and knob proportion P
 *                          (to 0.005), and is enabled when P < 1
 *   history N              nt_set_history N
 *   wait-view TOP SECS     wait until the view's top line (-scrollBack) is TOP. For real
 *                          keys and clicks (guitest.sh -keys). A deadline fails the test.
 *   expect-blank ROW C0 C1 fail unless every pixel of cells C0..C1 of view row ROW, as drawn
 *                          in the window, is the default background
 *   expect-color ROW C0 C1 RRGGBB   the same with the colour RRGGBB (to 0x20 a channel,
 *                          because the window depth can drop low bits)
 *   sel-set X0 L0 X1 L1    nt_sel_set (line space), then draw every row
 *   bench-draw N MAXMS PATH
 *                          draw the pending output, then N times: mark every row dirty,
 *                          -drawFrameNow, PSWait (so the time holds the window server). Writes
 *                          min, median and max ms, the mean (the loop's wall time / N; the
 *                          guest clock is coarse, so one frame's time is noisy), the rows and
 *                          the frames to PATH (a .stats file) and to hook.log. Fails when the
 *                          median is over MAXMS, or when a frame did not draw (the window is
 *                          not on screen, or a ?2026 hold).
 *   frames-mark            note the frame count of the hook window's view
 *   expect-frames MAX      fail unless the view drew at most MAX frames since frames-mark
 *                          (output that comes faster than the frames are drawn joins into
 *                          few frames: test/bench/flood.cmds)
 */
#import "NTTestHook.h"
#import "NTPane.h"
#import <AppKit/dpsclient.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <libc.h>

#define COLOR_SLACK 0x20

/* A sender for -[NTTermView scrollerAction:] that names the part, as a click would. */
@interface NTFakeScroller : NSObject
{
    NSScrollerPart part;
    float value;
}
- (id)initWithPart:(NSScrollerPart)p value:(float)v;
- (NSScrollerPart)hitPart;
- (float)floatValue;
@end

@implementation NTFakeScroller
- (id)initWithPart:(NSScrollerPart)p value:(float)v
{
    [super init];
    part = p;
    value = v;
    return self;
}
- (NSScrollerPart)hitPart { return part; }
- (float)floatValue { return value; }
@end

static const struct { const char *name; unichar ch; unsigned int flags; } pressNames[] = {
    { "up", NSUpArrowFunctionKey, NSNumericPadKeyMask | NSFunctionKeyMask },
    { "down", NSDownArrowFunctionKey, NSNumericPadKeyMask | NSFunctionKeyMask },
    { "left", NSLeftArrowFunctionKey, NSNumericPadKeyMask | NSFunctionKeyMask },
    { "right", NSRightArrowFunctionKey, NSNumericPadKeyMask | NSFunctionKeyMask },
    { "home", NSHomeFunctionKey, NSFunctionKeyMask }, { "end", NSEndFunctionKey, NSFunctionKeyMask },
    { "pgup", NSPageUpFunctionKey, NSFunctionKeyMask }, { "pgdn", NSPageDownFunctionKey, NSFunctionKeyMask },
    { "insert", NSInsertFunctionKey, NSFunctionKeyMask }, { "delete", NSDeleteFunctionKey, NSFunctionKeyMask },
    { "space", ' ', 0 }, { "return", 0x0D, 0 }, { "tab", 0x09, 0 }, { "escape", 0x1B, 0 },
    { "backspace", 0x7F, 0 }, { "enter", 0x03, NSNumericPadKeyMask }, { 0, 0, 0 } };

static NSTimer *viewTimer;
static unsigned long framesAtMark;
static int viewTop;
static double viewDeadline, viewStart;

@implementation NTTestHook (View)

/* The scroller of the active pane (M3: the scroller is in the pane, not in the content view). */
- (NSScroller *)viewScroller
{
    return [[wc activePane] scroller];
}

- (void)logView:(const char *)verb
{
    NSScroller *s = [self viewScroller];
    char msg[200];
    sprintf(msg, "%s: top %d history %d; scroller value %.4f proportion %.4f %s", verb,
            -[[wc view] scrollBack], nt_history_count([[wc session] term]),
            [s floatValue], [s knobProportion], [s isEnabled] ? "enabled" : "disabled");
    [self log:msg];
}

- (int)press:(char *)args
{
    char *name = strtok(args, " "), *mods = strtok(0, " ");
    unsigned int flags = 0;
    unichar c = 0, u;
    int i, found = 0;
    NSEvent *ev;

    if (!name) { [self fail:"press needs a name"]; return NT_VERB_STOP; }
    for (i = 0; pressNames[i].name; i++)
        if (strcmp(name, pressNames[i].name) == 0) {
            c = pressNames[i].ch;
            flags = pressNames[i].flags;
            found = 1;
        }
    if (!found && strlen(name) == 1) { c = (unsigned char)name[0]; found = 1; }
    if (!found) { [self fail:"press: unknown key name"]; return NT_VERB_STOP; }
    if (mods) {
        if (strstr(mods, "shift")) flags |= NSShiftKeyMask;
        if (strstr(mods, "ctrl")) flags |= NSControlKeyMask;
        if (strstr(mods, "alt")) flags |= NSAlternateKeyMask;
        if (strstr(mods, "cmd")) flags |= NSCommandKeyMask;
    }
    /* As OPENSTEP sends them (test/KEYS.txt): Control gives the control character, the
       unmodified character stays in charactersIgnoringModifiers. */
    u = c;
    if ((flags & NSControlKeyMask) && c >= '@' && c < 0x7F) u = c & 0x1F;
    ev = [NSEvent keyEventWithType:NSKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0
        windowNumber:[[wc window] windowNumber] context:[NSApp context]
        characters:[NSString stringWithCharacters:&u length:1]
        charactersIgnoringModifiers:[NSString stringWithCharacters:&c length:1]
        isARepeat:NO keyCode:0];
    [[wc window] sendEvent:ev];
    [self logView:"press"];
    return NT_VERB_GO;
}

- (int)scroller:(char *)rest
{
    NSScrollerPart part = NSScrollerKnob;
    float v = 0;
    char *end;
    NTFakeScroller *f;

    while (*rest == ' ') rest++;
    if (strcmp(rest, "up") == 0) part = NSScrollerDecrementLine;
    else if (strcmp(rest, "down") == 0) part = NSScrollerIncrementLine;
    else if (strcmp(rest, "pageup") == 0) part = NSScrollerDecrementPage;
    else if (strcmp(rest, "pagedown") == 0) part = NSScrollerIncrementPage;
    else {
        v = (float)strtod(rest, &end);
        if (end == rest || *end || v < 0 || v > 1) {
            [self fail:"scroller needs up, down, pageup, pagedown or a FRACTION from 0 to 1"];
            return NT_VERB_STOP;
        }
    }
    if (![self viewScroller]) { [self fail:"scroller: the window has no scroller"]; return NT_VERB_STOP; }
    f = [[NTFakeScroller alloc] initWithPart:part value:v];
    [[wc view] performSelector:@selector(scrollerAction:) withObject:f];
    [f release];
    [self logView:"scroller"];
    return NT_VERB_GO;
}

- (int)expectScroller:(char *)rest
{
    NSScroller *s = [self viewScroller];
    float v, p;
    char msg[300];

    [[wc view] drawFrameNow];
    if (sscanf(rest, "%f %f", &v, &p) != 2) { [self fail:"expect-scroller needs VALUE PROPORTION"]; return NT_VERB_STOP; }
    if (!s || fabs([s floatValue] - v) > 0.005 || fabs([s knobProportion] - p) > 0.005 ||
        (p < 0.995) != ([s isEnabled] != NO)) {
        sprintf(msg, "scroller shows value %.4f proportion %.4f %s, not %.4f %.4f",
                s ? [s floatValue] : -1.0, s ? [s knobProportion] : -1.0,
                s && [s isEnabled] ? "enabled" : "disabled", v, p);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    [self logView:"expect-scroller"];
    return NT_VERB_GO;
}

- (void)viewTick:(NSTimer *)tm
{
    char msg[200];

    if (finished || !wc) {
        [viewTimer invalidate];
        [viewTimer release];
        viewTimer = nil;
        return;
    }
    if (-[[wc view] scrollBack] == viewTop || NTNow() > viewDeadline) {
        [viewTimer invalidate];
        [viewTimer release];
        viewTimer = nil;
        if (-[[wc view] scrollBack] != viewTop) {
            sprintf(msg, "wait-view timeout: top is %d, not %d, after %.1f s",
                    -[[wc view] scrollBack], viewTop, NTNow() - viewStart);
            [self fail:msg];
            return;
        }
        sprintf(msg, "wait-view top %d after %.0f ms", viewTop, (NTNow() - viewStart) * 1000.0);
        [self log:msg];
        [self logView:"wait-view"];
        [self step];
    }
}

- (int)waitView:(char *)rest
{
    double secs = 0;

    if (sscanf(rest, "%d %lf", &viewTop, &secs) != 2 || secs <= 0) {
        [self fail:"wait-view needs TOP SECS"];
        return NT_VERB_STOP;
    }
    viewStart = NTNow();
    viewDeadline = viewStart + secs;
    /* The hook's own wait states are in NTTestHook.m: this verb stops the verb loop
       (NT_VERB_STOP without a failure) and its timer runs -step again. */
    viewTimer = [[NSTimer scheduledTimerWithTimeInterval:0.05 target:self
        selector:@selector(viewTick:) userInfo:nil repeats:YES] retain];
    return NT_VERB_STOP;
}

/* Pixel (x, y) of one plane of bitmap data, bpp bits (at most 32). */
static unsigned long pixelAt(const unsigned char *d, int bpr, int bpp, int x, int y)
{
    unsigned long v = 0, bit = (unsigned long)y * bpr * 8 + (unsigned long)x * bpp;
    int i;
    for (i = 0; i < bpp; i++, bit++) v = (v << 1) | ((d[bit >> 3] >> (7 - (bit & 7))) & 1);
    return v;
}

/* Read back the drawn pixels of cells c0..c1 of view row `row`: all one colour, and that
   colour rgb. Returns NT_VERB_GO, or fails the test. */
- (int)expectRow:(int)row from:(int)c0 to:(int)c1 color:(unsigned int)rgb
{
    NTTermView *v = [wc view];
    nt_term *t = [[wc session] term];
    NSSize cell = [v cellSize];
    NSBitmapImageRep *bm;
    NSColor *c;
    NSRect r;
    unsigned char *planes[5];
    unsigned long first[5];
    int w, h, bpp, bpr, x, y, p, np, bad = 0;
    unsigned int got;
    char msg[400];

    if (row < 0 || row >= nt_rows(t) || c0 < 0 || c1 < c0 || c1 >= nt_cols(t)) {
        [self fail:"expect-blank/expect-color: cells out of range"];
        return NT_VERB_STOP;
    }
    [v drawFrameNow];
    r = NSMakeRect(c0 * cell.width, (nt_rows(t) - 1 - row) * cell.height, (c1 - c0 + 1) * cell.width, cell.height);
    [v lockFocus];
    bm = [[NSBitmapImageRep alloc] initWithFocusedViewRect:r];
    c = NSReadPixel(NSMakePoint(r.origin.x + 0.5, r.origin.y + 0.5));
    [v unlockFocus];
    c = [c colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
    /* A planar bitmap (the guest window server gives one) has one plane for each sample. */
    np = bm ? ([bm isPlanar] ? [bm numberOfPlanes] : 1) : 0;
    bpp = bm ? ([bm isPlanar] ? [bm bitsPerSample] : [bm bitsPerPixel]) : 0;
    if (!bm || !c || np < 1 || np > 5 || bpp < 1 || bpp > 32) {
        sprintf(msg, "cannot read the pixels back (bitmap %s, %d planes, %d bits, colour %s)",
                bm ? "ok" : "nil", np, bpp, c ? "ok" : "nil");
        [bm release];
        [self fail:msg];
        return NT_VERB_STOP;
    }
    [bm getBitmapDataPlanes:planes];
    w = [bm pixelsWide];
    h = [bm pixelsHigh];
    bpr = [bm bytesPerRow];
    for (p = 0; p < np; p++) first[p] = pixelAt(planes[p], bpr, bpp, 0, 0);
    for (y = 0; y < h; y++)
        for (x = 0; x < w; x++)
            for (p = 0; p < np; p++)
                if (pixelAt(planes[p], bpr, bpp, x, y) != first[p]) { bad++; break; }
    [bm release];
    got = ((unsigned int)([c redComponent] * 255 + 0.5) << 16) | ((unsigned int)([c greenComponent] * 255 + 0.5) << 8) |
          (unsigned int)([c blueComponent] * 255 + 0.5);
    if (bad || abs((int)((got >> 16) & 255) - (int)((rgb >> 16) & 255)) > COLOR_SLACK ||
        abs((int)((got >> 8) & 255) - (int)((rgb >> 8) & 255)) > COLOR_SLACK ||
        abs((int)(got & 255) - (int)(rgb & 255)) > COLOR_SLACK) {
        sprintf(msg, "row %d cells %d-%d: %d of %d pixels differ from the first; first pixel #%06X, expected #%06X "
                "(%d planes of %d bits)", row, c0, c1, bad, w * h, got, rgb, np, bpp);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    sprintf(msg, "row %d cells %d-%d: %dx%d pixels, all #%06X (%d planes of %d bits)", row, c0, c1, w, h, got, np, bpp);
    [self log:msg];
    return NT_VERB_GO;
}

static int cmpDouble(const void *a, const void *b)
{
    double x = *(const double *)a, y = *(const double *)b;
    return x < y ? -1 : x > y ? 1 : 0;
}

- (int)benchDraw:(char *)rest
{
    NTTermView *v = [wc view];
    nt_term *t = [[wc session] term];
    char file[1024], p[1100], msg[1400];
    double maxMs, *ms, med, start, loop0, mean;
    unsigned long f0;
    int n, i, frames;
    FILE *f;

    if (sscanf(rest, "%d %lf %1023s", &n, &maxMs, file) != 3 || n < 1 || n > 1000 || maxMs <= 0) {
        [self fail:"bench-draw needs N (1 to 1000) MAXMS (> 0) PATH"];
        return NT_VERB_STOP;
    }
    [self absPath:file into:p];
    [v drawFrameNow];   /* the pending output is not part of the time */
    PSWait();
    ms = (double *)malloc(n * sizeof(double));
    if (!ms) { [self fail:"bench-draw: no memory"]; return NT_VERB_STOP; }
    f0 = [v frames];
    loop0 = NTNow();
    for (i = 0; i < n; i++) {
        nt_mark_all_dirty(t);
        start = NTNow();
        [v drawFrameNow];
        PSWait();
        ms[i] = (NTNow() - start) * 1000.0;
    }
    mean = (NTNow() - loop0) * 1000.0 / n;   /* the guest clock is coarse: this is the steady number */
    frames = (int)([v frames] - f0);
    qsort(ms, n, sizeof(double), cmpDouble);
    med = n % 2 ? ms[n / 2] : (ms[n / 2 - 1] + ms[n / 2]) / 2;
    sprintf(msg, "bench-draw %.900s: n %d min_ms %.1f median_ms %.1f max_ms %.1f mean_ms %.1f rows %d cols %d frames %d maxms %.1f",
            file, n, ms[0], med, ms[n - 1], mean, nt_rows(t), nt_cols(t), frames, maxMs);
    [self log:msg];
    f = fopen(p, "w");
    if (f) {
        fprintf(f, "n %d\nmin_ms %.1f\nmedian_ms %.1f\nmax_ms %.1f\nmean_ms %.1f\nrows %d\ncols %d\nframes %d\nmaxms %.1f\n",
                n, ms[0], med, ms[n - 1], mean, nt_rows(t), nt_cols(t), frames, maxMs);
        fclose(f);
        chmod(p, 0666);
    }
    free(ms);
    if (!f) { sprintf(msg, "bench-draw: cannot write %.600s", p); [self fail:msg]; return NT_VERB_STOP; }
    if (frames != n) {
        sprintf(msg, "bench-draw: %d of %d frames drew (the window is not on screen, or a ?2026 hold)", frames, n);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    if (med > maxMs) {
        sprintf(msg, "bench-draw %.600s: median %.1f ms is over MAXMS %.1f ms", file, med, maxMs);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    return NT_VERB_GO;
}

- (int)viewVerb:(const char *)verb rest:(char *)rest
{
    char tmp[256];

    if (strcmp(verb, "press") == 0) {
        strncpy(tmp, rest, 255);
        tmp[255] = 0;
        return [self press:tmp];
    }
    if (strcmp(verb, "scroller") == 0) return [self scroller:rest];
    if (strcmp(verb, "expect-scroller") == 0) return [self expectScroller:rest];
    if (strcmp(verb, "wait-view") == 0) return [self waitView:rest];
    if (strcmp(verb, "bench-draw") == 0) return [self benchDraw:rest];
    if (strcmp(verb, "frames-mark") == 0) {
        framesAtMark = [[wc view] frames];
        return NT_VERB_GO;
    }
    if (strcmp(verb, "expect-frames") == 0) {
        unsigned long n = [[wc view] frames] - framesAtMark;
        int max = atoi(rest);
        if (max < 1) { [self fail:"expect-frames needs MAX > 0"]; return NT_VERB_STOP; }
        sprintf(tmp, "expect-frames: %lu frames since frames-mark (at most %d)", n, max);
        if (n > (unsigned long)max) { [self fail:tmp]; return NT_VERB_STOP; }
        [self log:tmp];
        return NT_VERB_GO;
    }
    if (strcmp(verb, "expect-blank") == 0 || strcmp(verb, "expect-color") == 0) {
        nt_term *t = [[wc session] term];
        int row, c0, c1;
        unsigned int rgb = nt_rgb(t, NT_COLOR_DEFAULT, nt_mode(t, NT_MODE_REVERSE));
        int n = sscanf(rest, "%d %d %d %x", &row, &c0, &c1, &rgb);
        if (n != (verb[7] == 'b' ? 3 : 4)) {
            [self fail:"expect-blank needs ROW COL0 COL1; expect-color needs ROW COL0 COL1 RRGGBB"];
            return NT_VERB_STOP;
        }
        return [self expectRow:row from:c0 to:c1 color:rgb];
    }
    if (strcmp(verb, "sel-set") == 0) {
        nt_term *t = [[wc session] term];
        int x0, l0, x1, l1;
        if (sscanf(rest, "%d %d %d %d", &x0, &l0, &x1, &l1) != 4) { [self fail:"sel-set needs X0 L0 X1 L1"]; return NT_VERB_STOP; }
        nt_sel_set(t, x0, l0, x1, l1);
        nt_mark_all_dirty(t);
        [[wc view] drawFrameNow];
        return NT_VERB_GO;
    }
    if (strcmp(verb, "history") == 0) {
        int n = atoi(rest);
        if (n < 0 || (n == 0 && rest[0] != '0')) { [self fail:"history needs N >= 0"]; return NT_VERB_STOP; }
        if (nt_set_history([[wc session] term], n) < 0) { [self fail:"history: no memory"]; return NT_VERB_STOP; }
        [[wc view] drawFrameNow];
        [self logView:"history"];
        return NT_VERB_GO;
    }
    return NT_VERB_NOTMINE;
}

@end

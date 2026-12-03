/*
 * NTTermView.m: the terminal view.
 *
 * Draw cost is per PostScript operator, not per pixel (spike 4). So a row is
 * one rectfill for each run of one background colour, then one PSxshow (with
 * a width array of whole cells) for each run of one foreground colour and font.
 * Only dirty rows are drawn, at most every 25 ms. When the core reports a
 * scroll of a full-width region, NSCopyBits moves the pixels first.
 */
#import "NTTermView.h"
#import "NTGlyphs.h"
#import <AppKit/psops.h>
#include <string.h>

#define CELL_W 8.0
#define CELL_H 16.0
#define FONT_SIZE 13.0
#define FRAME_DELAY 0.025
#define SYNC_HOLD 0.150
#define MAXCOLS 1024

/* code[] values besides NeXTSTEP bytes */
#define C_BLANK -3
#define C_GLYPH -1
#define C_MISSING -2

static unsigned int curColor = 0xFFFFFFFF;

static void color(unsigned int c)
{
    if (c == curColor) return;
    curColor = c;
    PSsetrgbcolor(((c >> 16) & 255) / 255.0, ((c >> 8) & 255) / 255.0, (c & 255) / 255.0);
}

static unsigned int half(unsigned int fg, unsigned int bg)
{
    return (((((fg >> 16) & 255) + ((bg >> 16) & 255)) / 2) << 16) |
           (((((fg >> 8) & 255) + ((bg >> 8) & 255)) / 2) << 8) |
           (((fg & 255) + (bg & 255)) / 2);
}

@implementation NTTermView

+ (NSSize)cellSize { return NSMakeSize(CELL_W, CELL_H); }

- (id)initWithSession:(NTSession *)s
{
    static NSString *names[4] = { @"Courier", @"Courier-Bold", @"Courier-Oblique", @"Courier-BoldOblique" };
    nt_term *t = [s term];
    int i;

    [super initWithFrame:NSMakeRect(0, 0, nt_cols(t) * CELL_W, nt_rows(t) * CELL_H)];
    session = s;
    cw = CELL_W;
    ch = CELL_H;
    for (i = 0; i < 4; i++) {
        fonts[i] = [[NSFont fontWithName:names[i] size:FONT_SIZE] retain];
        if (!fonts[i]) fonts[i] = [fonts[0] retain];
    }
    base = (float)(int)(-[fonts[0] descender] + (ch - FONT_SIZE) / 2 + 0.99);
    advLen = MAXCOLS;
    adv = (float *)malloc(sizeof(float) * advLen);
    for (i = 0; i < advLen; i++) adv[i] = cw;
    altIsMeta = YES;
    [self registerForDraggedTypes:[NSArray arrayWithObject:NSFilenamesPboardType]];
    [self allocateGState];
    /* Timers that we invalidate later through a pointer are retained. */
    blinkTimer = [[NSTimer scheduledTimerWithTimeInterval:0.5 target:self
        selector:@selector(blinkTick:) userInfo:nil repeats:YES] retain];
    return self;
}

- (void)dealloc
{
    int i;
    [blinkTimer invalidate];
    [blinkTimer release];
    [frameTimer invalidate];
    [frameTimer release];
    for (i = 0; i < 4; i++) [fonts[i] release];
    free(adv);
    [pboard release];
    [super dealloc];
}

- (void)detach
{
    [blinkTimer invalidate];
    [blinkTimer release];
    blinkTimer = nil;
    [frameTimer invalidate];
    [frameTimer release];
    frameTimer = nil;
    probeTarget = nil;
    session = nil;
}

- (NSSize)contentSizeForCols:(int)c rows:(int)r { return NSMakeSize(c * cw, r * ch); }
- (BOOL)isOpaque { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (unsigned long)frames { return frames; }
- (unsigned long)copyFrames { return copyFrames; }
- (double)drawTotalMs { return drawTotal * 1000.0; }
- (double)drawMaxMs { return drawMax * 1000.0; }
- (void)setProbeTarget:(id)t { probeTarget = t; }
- (int)scrollBack { return scrollBack; }

/* M2.4 writes the scrollback view. Until then the view shows only the live screen. */
- (void)revealLine:(int)line
{
}

- (void)setScroller:(id)s
{
}

- (void)scrollToBottom
{
}

/* ---------------------------------------------------------------- drawing */

- (void)drawRow:(int)y
{
    static unsigned int fgv[MAXCOLS], bgv[MAXCOLS];
    static int code[MAXCOLS];
    static unsigned char fnt[MAXCOLS], wid[MAXCOLS];
    static char str[MAXCOLS + 1];
    nt_term *t = [session term];
    const nt_cell *r = nt_row(t, y);
    int cols = nt_cols(t), rows = nt_rows(t);
    int reverse = nt_mode(t, NT_MODE_REVERSE);
    int x, e, s, last, n, cx, cy, curFont = -1, shape, cursorHere;
    float py = (rows - 1 - y) * ch;
    unsigned int curRGB = nt_cursor_rgb(t);

    if (cols > MAXCOLS) cols = MAXCOLS;
    for (x = 0; x < cols; x++) {
        const nt_cell *c = &r[x];
        unsigned int f = nt_rgb(t, c->fg, 1), b = nt_rgb(t, c->bg, 0), tmp;
        if (((c->attr & NT_ATTR_INVERSE) != 0) != (reverse != 0)) { tmp = f; f = b; b = tmp; }
        if (c->attr & NT_ATTR_FAINT) f = half(f, b);
        fgv[x] = f;
        bgv[x] = b;
        wid[x] = c->width;
        fnt[x] = ((c->attr & NT_ATTR_BOLD) ? 1 : 0) | ((c->attr & NT_ATTR_ITALIC) ? 2 : 0);
        if (c->width == 0 || c->ch == 0 || c->ch == ' ' || (c->attr & NT_ATTR_INVISIBLE)) code[x] = C_BLANK;
        else if (c->width == 1 && nt_to_nextstep(c->ch) >= 0x20) code[x] = nt_to_nextstep(c->ch);
        else if (NTGlyphHas(c->ch)) code[x] = C_GLYPH;
        else code[x] = C_MISSING;
    }

    /* A focused block cursor is part of the colours: cursor colour behind, cell background in front. */
    cursorHere = nt_cursor(t, &cx, &cy) && cy == y && cx < cols && !(blinkOff && nt_cursor_blink(t));
    shape = nt_cursor_shape(t);
    if (cursorHere && focused && shape == NT_CURSOR_BLOCK) {
        fgv[cx] = bgv[cx];
        bgv[cx] = curRGB;
        if (wid[cx] == 2 && cx + 1 < cols) bgv[cx + 1] = curRGB;
    }

    /* backgrounds */
    for (x = 0; x < cols; x = e) {
        for (e = x + 1; e < cols && bgv[e] == bgv[x]; e++) ;
        color(bgv[x]);
        PSrectfill(x * cw, py, (e - x) * cw, ch);
    }

    /* text */
    for (x = 0; x < cols; ) {
        if (code[x] == C_BLANK) { x++; continue; }
        if (code[x] < 0) {
            float w = (wid[x] == 2 ? 2 : 1) * cw;
            if (code[x] == C_GLYPH) NTGlyphDraw(r[x].ch, x * cw, py, w, ch, fgv[x], bgv[x]);
            else NTGlyphMissing(x * cw, py, w, ch, fgv[x]);
            curColor = 0xFFFFFFFF;
            x++;
            continue;
        }
        /* a run of font characters with one colour and font; blanks join it */
        s = x;
        last = x;
        for (e = x + 1; e < cols; e++) {
            if (code[e] == C_BLANK && wid[e] != 0) continue;
            if (code[e] >= 0 && fgv[e] == fgv[s] && fnt[e] == fnt[s]) { last = e; continue; }
            break;
        }
        for (n = 0, e = s; e <= last; e++, n++) str[n] = code[e] >= 0 ? (char)code[e] : ' ';
        str[n] = 0;
        if (fnt[s] != curFont) { [fonts[fnt[s]] set]; curFont = fnt[s]; }
        color(fgv[s]);
        PSmoveto(s * cw, py + base);
        PSxshow(str, adv, n);
        x = last + 1;
    }

    /* underline, double underline, strike */
    for (x = 0; x < cols; x++) {
        unsigned short a = r[x].attr;
        float w = (wid[x] == 2 ? 2 : 1) * cw;
        if (!(a & (NT_ATTR_UNDERLINE | NT_ATTR_DUNDERLINE | NT_ATTR_STRIKE)) || (a & NT_ATTR_INVISIBLE)) continue;
        color(fgv[x]);
        if (a & (NT_ATTR_UNDERLINE | NT_ATTR_DUNDERLINE)) PSrectfill(x * cw, py + base - 2, w, 1);
        if (a & NT_ATTR_DUNDERLINE) PSrectfill(x * cw, py + base - 4, w, 1);
        if (a & NT_ATTR_STRIKE) PSrectfill(x * cw, py + (float)(int)(ch / 2), w, 1);
    }

    /* other cursor forms */
    if (cursorHere && !(focused && shape == NT_CURSOR_BLOCK)) {
        float x0 = cx * cw, w = (wid[cx] == 2 ? 2 : 1) * cw;
        color(curRGB);
        if (!focused) {
            PSrectfill(x0, py, w, 1);
            PSrectfill(x0, py + ch - 1, w, 1);
            PSrectfill(x0, py, 1, ch);
            PSrectfill(x0 + w - 1, py, 1, ch);
        } else if (shape == NT_CURSOR_UNDERLINE) PSrectfill(x0, py, w, 2);
        else PSrectfill(x0, py, 2, ch);
    }
}

- (void)drawRect:(NSRect)rect
{
    nt_term *t = [session term];
    NSRect b = [self bounds];
    int y, top, bot;

    if (!session) return;
    curColor = 0xFFFFFFFF;
    color(nt_rgb(t, NT_COLOR_DEFAULT, nt_mode(t, NT_MODE_REVERSE)));
    PSrectfill(0, 0, b.size.width, b.size.height);
    /* A full draw makes any pending scroll copy wrong: take it and drop it. */
    nt_take_scroll(t, &top, &bot);
    for (y = 0; y < nt_rows(t); y++) [self drawRow:y];
    nt_clear_dirty(t);
}

- (void)drawFrameNow
{
    nt_term *t = [session term];
    int y, n, top, bot, rows = nt_rows(t), any = 0;
    double t0 = NTNow(), dt;

    [frameTimer invalidate];
    [frameTimer release];
    frameTimer = nil;
    if (!session) return;
    if (nt_mode(t, NT_MODE_SYNC)) {
        if (syncStart == 0) syncStart = t0;
        if (t0 - syncStart < SYNC_HOLD) {
            frameTimer = [[NSTimer scheduledTimerWithTimeInterval:SYNC_HOLD - (t0 - syncStart) + 0.001
                target:self selector:@selector(frameTick:) userInfo:nil repeats:NO] retain];
            return;
        }
    }
    syncStart = 0;
    if (![self window] || ![[self window] isVisible]) return;

    [self lockFocus];
    curColor = 0xFFFFFFFF;
    n = nt_take_scroll(t, &top, &bot);
    if (n != 0) {
        int lo = top + (n > 0 ? n : 0), hi = bot + (n < 0 ? n : 0);
        NSRect src = NSMakeRect(0, (rows - 1 - hi) * ch, nt_cols(t) * cw, (hi - lo + 1) * ch);
        NSCopyBits([self gState], src, NSMakePoint(0, src.origin.y + n * ch));
        copyFrames++;
    }
    for (y = 0; y < rows; y++)
        if (nt_dirty(t, y)) { [self drawRow:y]; any++; }
    [self unlockFocus];
    [[self window] flushWindow];
    nt_clear_dirty(t);
    if (any == rows) fullFrames++;
    frames++;
    dt = NTNow() - t0;
    drawTotal += dt;
    if (dt > drawMax) drawMax = dt;
}

- (void)frameTick:(NSTimer *)tm
{
    [frameTimer release];
    frameTimer = nil;
    [self drawFrameNow];
}

- (void)scheduleFrame
{
    if (!session) return;
    /* ?2026 reset during a hold: draw now, not at the end of the 150 ms */
    if (syncStart != 0 && !nt_mode([session term], NT_MODE_SYNC)) {
        [self drawFrameNow];
        return;
    }
    if (!frameTimer)
        frameTimer = [[NSTimer scheduledTimerWithTimeInterval:FRAME_DELAY target:self
            selector:@selector(frameTick:) userInfo:nil repeats:NO] retain];
}

/* Draw the cursor row again (focus or blink change). Pending output goes first,
   so that no scroll copy is left behind a row that this draws. */
- (void)redrawCursorRow
{
    nt_term *t = [session term];
    int cx, cy;

    if (!session) return;
    if (frameTimer) [self drawFrameNow];
    if (frameTimer || ![self window] || ![[self window] isVisible]) return;
    nt_cursor(t, &cx, &cy);
    [self lockFocus];
    curColor = 0xFFFFFFFF;
    [self drawRow:cy];
    [self unlockFocus];
    [[self window] flushWindow];
}

- (void)blinkTick:(NSTimer *)tm
{
    nt_term *t = [session term];
    if (!session) return;
    if (!nt_cursor_blink(t) || !focused) {
        if (blinkOff) { blinkOff = NO; [self redrawCursorRow]; }
        return;
    }
    blinkOff = !blinkOff;
    [self redrawCursorRow];
}

- (void)setFocused:(BOOL)f
{
    if (f == focused || !session) return;
    focused = f;
    blinkOff = NO;
    nt_focus([session term], f);
    {
        char buf[64];
        int n;
        while ((n = nt_reply([session term], buf, sizeof(buf))) > 0) [session write:buf length:n];
    }
    [self redrawCursorRow];
}

/* ------------------------------------------------------------------- input */

- (void)keyDown:(NSEvent *)ev
{
    NSString *s = [ev characters], *sn = [ev charactersIgnoringModifiers];
    unichar a[32], b[32];
    int na = [s length], nb = [sn length], n;
    char buf[64];

    if (!session) return;
    if (na > 32) na = 32;
    if (nb > 32) nb = 32;
    [s getCharacters:a range:NSMakeRange(0, na)];
    [sn getCharacters:b range:NSMakeRange(0, nb)];
    if (probeTarget) {
        id pt = probeTarget;
        probeTarget = nil;
        [pt probeKeyArrived:[NSString stringWithFormat:@"U+%04X flags 0x%08X",
            na ? a[0] : 0, [ev modifierFlags]]];
        return;
    }
    n = nt_key_openstep([session term], a, na, b, nb, [ev modifierFlags], altIsMeta, buf, sizeof(buf));
    if (n > 0) [session write:buf length:n];
}

@end

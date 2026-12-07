/*
 * NTTermView.m: the terminal view.
 *
 * Draw cost is per PostScript operator, not per pixel (spike 4). So a row is
 * one rectfill for each run of one background colour, then one PSxshow (with
 * a width array of whole cells) for each run of one foreground colour and font.
 * Only dirty rows are drawn, at most every 25 ms. When the core reports a
 * scroll of a full-width region, NSCopyBits moves the pixels first.
 *
 * Scrollback: the view shows lines -scrollBack .. -scrollBack+rows-1 (line space,
 * nt.h). While scrollBack > 0, each push into the scrollback adds one to it, so
 * the view keeps showing the same lines; then it is clamped to the history count.
 * While scrollBack > 0 there is no scroll copy and no cursor, and every frame
 * draws all rows. The alternate screen has no scrollback view (scrollBack 0).
 */
#import "NTTermView.h"
#import "NTGlyphs.h"
#import <AppKit/psops.h>
#include <string.h>

/* The cell of a new view: Courier 13 (test/FONTS.txt). The pane sets the profile's font. */
#define CELL_W 8.0
#define CELL_H 16.0
#define BASELINE 4.0
#define FONT_SIZE 13.0
#define FRAME_DELAY 0.025
#define FLASH_SECS 0.1
#define FAKE_BOLD_MIN_CW 9   /* no bold second pass in a narrower cell (M4.3 design review) */
#define SYNC_HOLD 0.150
#define MAXCOLS 1024
#define BG_IMAGE_RUNS 8    /* more background runs in a row than this: one image (test/PERF.txt) */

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

- (NSSize)cellSize { return NSMakeSize(cw, ch); }
- (NSString *)fontFamily { return fontFamily; }
- (float)fontSize { return fontSize; }
- (float)baseline { return base; }
- (unsigned int)selectionRGB { return selRGB; }
- (unsigned int)selectionTextRGB { return selTextRGB; }
- (unsigned int)cursorTextRGB { return curTextRGB; }
- (BOOL)altIsMeta { return altIsMeta; }
- (void)setAltIsMeta:(BOOL)a { altIsMeta = a; }

- (void)setFontFamily:(NSString *)family size:(float)size cell:(NSSize)cell baseline:(float)b
{
    static NSString *suffix[4] = { @"", @"-Bold", @"-Oblique", @"-BoldOblique" };
    NSFont *f[4];
    float d;
    int i;

    BOOL fake[4];

    for (i = 0; i < 4; i++) {
        f[i] = [[NSFont fontWithName:[family stringByAppendingString:suffix[i]] size:size] retain];
        fake[i] = NO;
        if (!f[i] && i > 0) {
            f[i] = [f[0] retain];
            /* bold or bold oblique: the second pass, but not in a cell under FAKE_BOLD_MIN_CW px
               (Ohlfs 9, 10 and 12, cells of 5, 6 and 8 px: W w M m fill to solid blocks) */
            fake[i] = (i & 1) != 0 && cell.width >= FAKE_BOLD_MIN_CW;
        }
    }
    if (!f[0]) {   /* no such font: keep the old one */
        for (i = 1; i < 4; i++) [f[i] release];
        return;
    }
    for (i = 0; i < 4; i++) {
        [fonts[i] release];
        fonts[i] = f[i];
        fakeBold[i] = fake[i];
    }
    family = [family copy];   /* copy first: family may be fontFamily itself */
    [fontFamily release];
    fontFamily = family;
    fontSize = size;
    cw = cell.width;
    ch = cell.height;
    base = b;
    for (i = 0; i < advLen; i++) adv[i] = cw;
    /* Underline at base - ch/8 (row 2 above the cell bottom at 16 px, today's row); the double
       underline 2 rows below it, so a 1 px gap shows (rows 2 and 0 at 16 px and at 14 px with
       baseline 3). Both stay inside the cell. */
    d = (float)(int)(ch / 8);
    ul1 = base - d;
    ul2 = ul1 - 2;
    if (ul2 < 0) ul2 = 0;
    if (ul1 <= ul2) ul1 = ul2 + 1;
    if (session) nt_mark_all_dirty([session term]);
    [self setNeedsDisplay:YES];
}

- (void)setSelection:(unsigned int)sel selectionText:(unsigned int)selText cursorText:(unsigned int)curText
{
    selRGB = sel;
    selTextRGB = selText;
    curTextRGB = curText;
    if (session) nt_mark_all_dirty([session term]);
}

- (id)initWithSession:(NTSession *)s
{
    nt_term *t = [s term];

    [super initWithFrame:NSMakeRect(0, 0, nt_cols(t) * CELL_W, nt_rows(t) * CELL_H)];
    session = s;
    advLen = MAXCOLS;
    adv = (float *)malloc(sizeof(float) * advLen);
    selRGB = selTextRGB = curTextRGB = NT_THEME_NONE;
    [self setFontFamily:@"Courier" size:FONT_SIZE cell:NSMakeSize(CELL_W, CELL_H) baseline:BASELINE];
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
    [flashTimer invalidate];
    [flashTimer release];
    [blinkTimer invalidate];
    [blinkTimer release];
    [frameTimer invalidate];
    [frameTimer release];
    for (i = 0; i < 4; i++) [fonts[i] release];
    [fontFamily release];
    free(adv);
    [pboard release];
    [super dealloc];
}

- (void)detach
{
    [scroller setTarget:nil];
    scroller = nil;
    [blinkTimer invalidate];
    [blinkTimer release];
    blinkTimer = nil;
    [frameTimer invalidate];
    [frameTimer release];
    frameTimer = nil;
    [flashTimer invalidate];
    [flashTimer release];
    flashTimer = nil;
    probeTarget = nil;
    [self forgetAnchor];   /* the static anchor pointer must not outlive this view */
    session = nil;
}

- (BOOL)isOpaque { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }

/* The first responder is the active pane's view (M3). It is focused while its window is
   key; the pane (the superview) makes itself the active pane of its tab. */
- (BOOL)becomeFirstResponder
{
    NSEvent *ev = [NSApp currentEvent];

    /* A left click in this view made it the first responder: the pane becomes active from a click. */
    activatingClick = ev && [ev type] == NSLeftMouseDown && [ev window] == [self window] &&
        NSPointInRect([self convertPoint:[ev locationInWindow] fromView:nil], [self bounds]);
    if (activatingClick) {
        activatingTime = [ev timestamp];
        activatingWindow = [ev windowNumber];
        activatingPoint = [ev locationInWindow];
    }
    [self setFocused:[[self window] isKeyWindow]];
    if ([[self superview] respondsToSelector:@selector(termViewBecameFirstResponder)])
        [[self superview] performSelector:@selector(termViewBecameFirstResponder)];
    return YES;
}

- (BOOL)resignFirstResponder
{
    activatingClick = NO;
    [self setFocused:NO];
    return YES;
}

- (BOOL)takeActivatingClick:(NSEvent *)ev
{
    BOOL same = activatingClick && ev && [ev type] == NSLeftMouseDown &&
        [ev timestamp] == activatingTime && [ev windowNumber] == activatingWindow &&
        [ev locationInWindow].x == activatingPoint.x && [ev locationInWindow].y == activatingPoint.y;
    activatingClick = NO;
    return same;
}
- (unsigned long)frames { return frames; }
- (unsigned long)copyFrames { return copyFrames; }
- (double)drawTotalMs { return drawTotal * 1000.0; }
- (double)drawMaxMs { return drawMax * 1000.0; }
- (void)setProbeTarget:(id)t { probeTarget = t; }

/* ------------------------------------------------------------- scrollback */

/* Keep scrollBack in 0 .. the history count (0 on the alternate screen). A view that
   leaves the scrollback this way has history on the screen: every row must draw again. */
- (void)clampScroll
{
    nt_term *t = [session term];
    int hist = nt_history_count(t), was = scrollBack;

    if (nt_mode(t, NT_MODE_ALT_SCREEN)) scrollBack = 0;
    if (scrollBack > hist) scrollBack = hist;
    if (scrollBack < 0) scrollBack = 0;
    if (was > 0 && scrollBack == 0) nt_mark_all_dirty(t);
}

/* Call before each use of scrollBack: while the view is scrolled back, it follows
   the pushes into the scrollback, so that it shows the same lines. */
- (void)followPushes
{
    unsigned long now;

    if (!session) return;
    now = nt_history_pushed([session term]);
    if (scrollBack > 0) scrollBack += (long)(now - lastPushed);
    lastPushed = now;
    [self clampScroll];
}

/* Up to date also between a push and the next frame. */
- (int)scrollBack
{
    [self followPushes];
    return scrollBack;
}

/* The scroller: value 0 puts the oldest line at the top, 1 is the live screen. */
- (void)updateScroller
{
    nt_term *t;
    int hist, rows;
    float v, p;
    BOOL on;

    if (!session || !scroller) return;
    t = [session term];
    hist = nt_mode(t, NT_MODE_ALT_SCREEN) ? 0 : nt_history_count(t);
    rows = nt_rows(t);
    on = hist > 0;
    v = on ? (float)(hist - scrollBack) / hist : 1.0;
    p = (float)rows / (hist + rows);
    if (on != [scroller isEnabled]) [scroller setEnabled:on];
    if (v != [scroller floatValue] || p != [scroller knobProportion])
        [scroller setFloatValue:v knobProportion:p];
}

/* Show n lines above the bottom (clamped), and draw every row now. */
- (void)scrollTo:(int)n
{
    if (!session) return;
    [self followPushes];
    if (n == scrollBack) return;
    scrollBack = n;
    [self clampScroll];
    [self updateScroller];
    if ([self window] && [[self window] isVisible]) {
        [self display];
        [[self window] flushWindow];
    }
}

- (void)revealLine:(int)line
{
    int rows;

    if (!session) return;
    [self followPushes];
    rows = nt_rows([session term]);
    if (line < -scrollBack) [self scrollTo:-line];
    else if (line > -scrollBack + rows - 1) [self scrollTo:rows - 1 - line];
}

- (void)setScroller:(id)s
{
    scroller = s;
    [scroller setTarget:self];
    [scroller setAction:@selector(scrollerAction:)];
    [self updateScroller];
}

- (void)scrollToBottom
{
    if (scrollBack != 0) [self scrollTo:0];
}

/* The scroller's action: one line, one page (rows - 1), or the knob. */
- (void)scrollerAction:(NSScroller *)sender
{
    int rows, page;

    if (!session) return;
    [self followPushes];
    rows = nt_rows([session term]);
    page = rows > 1 ? rows - 1 : 1;
    switch ([sender hitPart]) {
    case NSScrollerDecrementLine: [self scrollTo:scrollBack + 1]; break;
    case NSScrollerIncrementLine: [self scrollTo:scrollBack - 1]; break;
    case NSScrollerDecrementPage: [self scrollTo:scrollBack + page]; break;
    case NSScrollerIncrementPage: [self scrollTo:scrollBack - page]; break;
    case NSScrollerKnob:
    case NSScrollerKnobSlot:
        [self scrollTo:(int)((1.0 - [sender floatValue]) * nt_history_count([session term]) + 0.5)];
        break;
    default: break;
    }
    /* scrollTo: does not touch the scroller when nothing moved: put the knob back on the line. */
    [self updateScroller];
}

/* ---------------------------------------------------------------- drawing */

- (void)drawRow:(int)y
{
    static unsigned int fgv[MAXCOLS], bgv[MAXCOLS];
    static int code[MAXCOLS];
    static unsigned char fnt[MAXCOLS], wid[MAXCOLS];
    static char str[MAXCOLS + 1];
    static nt_cell vrow[MAXCOLS];
    static const nt_cell blank = { 0, NT_COLOR_DEFAULT, NT_COLOR_DEFAULT, 0, 1, 0 };
    nt_term *t = [session term];
    int line = y - scrollBack, nc;
    const nt_cell *r = nt_line(t, line, &nc);
    int cols = nt_cols(t), rows = nt_rows(t);
    int reverse = nt_mode(t, NT_MODE_REVERSE);
    int x, e, s, last, n, cx, cy, curFont = -1, shape, cursorHere, x0, l0, x1, l1, selRow, sel = 0;
    float py = (rows - 1 - y) * ch;
    unsigned int curRGB = nt_cursor_rgb(t);

    if (cols > MAXCOLS) cols = MAXCOLS;
    /* A scrollback line has only its first nc cells; the rest draw blank. So does a wide
       character whose right half is past the end (the rule of nt_dump_view). */
    if (!r || line < 0) {
        n = !r ? 0 : nc > cols ? cols : nc;
        for (x = 0; x < cols; x++)
            vrow[x] = x < n && !(r[x].width == 2 && x + 1 >= n) ? r[x] : blank;
        r = vrow;
    }
    selRow = nt_sel_get(t, &x0, &l0, &x1, &l1) && line >= l0 && line <= l1;
    for (x = 0; x < cols; x++) {
        const nt_cell *c = &r[x];
        unsigned int f = nt_rgb(t, c->fg, 1), b = nt_rgb(t, c->bg, 0), tmp;
        if (((c->attr & NT_ATTR_INVERSE) != 0) != (reverse != 0)) { tmp = f; f = b; b = tmp; }
        /* a selected cell draws inverse; the right half of a wide character follows its left half */
        if (selRow && !(c->width == 0 && x > 0)) sel = nt_sel_has(t, x, line);
        else if (!selRow) sel = 0;
        if (sel && selRGB != NT_THEME_NONE) {   /* a theme selection colour */
            b = selRGB;
            if (selTextRGB != NT_THEME_NONE) f = selTextRGB;
        } else if (sel) { tmp = f; f = b; b = tmp; }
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
    cursorHere = scrollBack == 0 && nt_cursor(t, &cx, &cy) && cy == y && cx < cols &&
        !(blinkOff && nt_cursor_blink(t));
    shape = nt_cursor_shape(t);
    if (cursorHere && focused && shape == NT_CURSOR_BLOCK) {
        fgv[cx] = curTextRGB != NT_THEME_NONE ? curTextRGB : bgv[cx];
        bgv[cx] = curRGB;
        if (wid[cx] == 2 && cx + 1 < cols) bgv[cx + 1] = curRGB;
    }

    /* backgrounds: one rectfill for each run of one colour; a row of many runs draws as one
       image, one pixel for each cell, scaled to the cells (one operator, not one for each run;
       test/PERF.txt) */
    for (x = 1, n = 1; x < cols; x++) if (bgv[x] != bgv[x - 1]) n++;
    if (n > BG_IMAGE_RUNS) {
        static unsigned char rgb[MAXCOLS * 3];
        const unsigned char *planes[5];
        for (x = 0; x < cols; x++) {
            rgb[x * 3] = (bgv[x] >> 16) & 255;
            rgb[x * 3 + 1] = (bgv[x] >> 8) & 255;
            rgb[x * 3 + 2] = bgv[x] & 255;
        }
        planes[0] = rgb;
        planes[1] = planes[2] = planes[3] = planes[4] = 0;
        NSDrawBitmap(NSMakeRect(0, py, cols * cw, ch), cols, 1, 8, 3, 24, cols * 3, NO, NO,
            NSDeviceRGBColorSpace, planes);
        curColor = 0xFFFFFFFF;
    } else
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
        if (fakeBold[fnt[s]]) {   /* no bold face: the regular face again, 1 px to the right */
            PSmoveto(s * cw + 1, py + base);
            PSxshow(str, adv, n);
        }
        x = last + 1;
    }

    /* underline, double underline, strike */
    for (x = 0; x < cols; x++) {
        unsigned short a = r[x].attr;
        float w = (wid[x] == 2 ? 2 : 1) * cw;
        if (!(a & (NT_ATTR_UNDERLINE | NT_ATTR_DUNDERLINE | NT_ATTR_STRIKE)) || (a & NT_ATTR_INVISIBLE)) continue;
        color(fgv[x]);
        if (a & (NT_ATTR_UNDERLINE | NT_ATTR_DUNDERLINE)) PSrectfill(x * cw, py + ul1, w, 1);
        if (a & NT_ATTR_DUNDERLINE) PSrectfill(x * cw, py + ul2, w, 1);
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
    [self followPushes];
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
    [self followPushes];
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
    if (scrollBack > 0) {
        /* The view shows other lines than the screen: no copy, and every row. */
        for (y = 0; y < rows; y++) [self drawRow:y];
        any = rows;
    } else {
        if (n != 0) {
            int lo = top + (n > 0 ? n : 0), hi = bot + (n < 0 ? n : 0);
            NSRect src = NSMakeRect(0, (rows - 1 - hi) * ch, nt_cols(t) * cw, (hi - lo + 1) * ch);
            NSCopyBits([self gState], src, NSMakePoint(0, src.origin.y + n * ch));
            copyFrames++;
        }
        for (y = 0; y < rows; y++)
            if (nt_dirty(t, y)) { [self drawRow:y]; any++; }
    }
    [self unlockFocus];
    [[self window] flushWindow];
    nt_clear_dirty(t);
    [self updateScroller];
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
    if (scrollBack > 0) return;   /* no cursor in the scrollback; the row shows another line */
    nt_cursor(t, &cx, &cy);
    [self lockFocus];
    curColor = 0xFFFFFFFF;
    [self drawRow:cy];
    [self unlockFocus];
    [[self window] flushWindow];
}

- (void)cursorDefaultChanged
{
    blinkOff = NO;
    [self redrawCursorRow];   /* a blink-only change marks no row dirty */
}

- (void)historyChanged
{
    if (!session) return;
    [self followPushes];
    [self clampScroll];
    [self updateScroller];
    nt_mark_all_dirty([session term]);
    [self drawFrameNow];
}

- (void)flashEnd:(NSTimer *)tm
{
    [flashTimer release];
    flashTimer = nil;
    if (!session) return;
    nt_mark_all_dirty([session term]);
    [self drawFrameNow];
}

- (BOOL)flash
{
    nt_term *t = [session term];
    NSRect b = [self bounds];

    if (!session || ![self window] || ![[self window] isVisible]) return NO;
    if (frameTimer) [self drawFrameNow];   /* pending output first */
    [self lockFocus];
    curColor = 0xFFFFFFFF;
    color(nt_rgb(t, NT_COLOR_DEFAULT, !nt_mode(t, NT_MODE_REVERSE)));
    PSrectfill(0, 0, b.size.width, b.size.height);
    curColor = 0xFFFFFFFF;
    [self unlockFocus];
    [[self window] flushWindow];
    [flashTimer invalidate];
    [flashTimer release];
    flashTimer = [[NSTimer scheduledTimerWithTimeInterval:FLASH_SECS target:self
        selector:@selector(flashEnd:) userInfo:nil repeats:NO] retain];
    return YES;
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
    /* Shift-Page Up and Shift-Page Down (Shift only) page the scrollback by rows - 1 on the
       main screen. On the alternate screen the key goes to the program. */
    if (nb >= 1 && (b[0] == NSPageUpFunctionKey || b[0] == NSPageDownFunctionKey) &&
        ([ev modifierFlags] & (NSShiftKeyMask | NSControlKeyMask | NSAlternateKeyMask | NSCommandKeyMask))
            == NSShiftKeyMask &&
        !nt_mode([session term], NT_MODE_ALT_SCREEN)) {
        int rows = nt_rows([session term]), page = rows > 1 ? rows - 1 : 1;
        [self followPushes];
        [self scrollTo:scrollBack + (b[0] == NSPageUpFunctionKey ? page : -page)];
        return;
    }
    n = nt_key_openstep([session term], a, na, b, nb, [ev modifierFlags], altIsMeta, buf, sizeof(buf));
    /* a key that sends bytes shows the live screen first */
    if (n > 0) {
        [self scrollToBottom];
        [session write:buf length:n];
    }
}

@end

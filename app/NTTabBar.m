/*
 * NTTabBar.m: see NTTabBar.h.
 *
 * Look (OPENSTEP greys): a dark grey bar; inactive tabs are light grey bezels 2 px lower than
 * the active tab, with a black bottom edge; the active tab is full height, in the background
 * of its active pane, with no bottom edge. The close box is a small button with an X, as in
 * the title bar. The activity mark is a black dot at the right end of the tab.
 */
#import "NTTabBar.h"
#import "NTWindowController.h"
#import "NTPaneTree.h"
#import "NTUTF8.h"
#import <AppKit/psops.h>
#include <string.h>

#define CLOSE_SIZE 11.0
#define CLOSE_X 4.0         /* from the left of the tab */
#define CLOSE_Y 4.0         /* from the bottom of the bar */
#define MARK_R 3.0
#define MARK_X 9.0          /* the mark centre, from the right of the tab */
#define INACTIVE_DROP 2.0   /* inactive tabs are this much lower than the bar */

@implementation NTTabBar

+ (float)barHeight { return 20.0; }

- (id)initWithFrame:(NSRect)f
{
    [super initWithFrame:f];
    downTab = -1;
    clickedTab = -1;
    return self;
}

- (void)setTarget:(id)t { target = t; }
- (int)clickedTab { return clickedTab; }
- (BOOL)clickedClose { return clickedClose; }
- (BOOL)isOpaque { return YES; }
- (BOOL)acceptsFirstResponder { return NO; }

- (int)count { return target ? [target tabCount] : 0; }

/* Equal widths; the last tab takes the pixels that the division leaves. */
- (NSRect)rectOfTab:(int)i
{
    NSRect b = [self bounds];
    int n = [self count];
    float w = n > 0 ? (float)(int)(b.size.width / n) : b.size.width;
    float x = i * w;
    if (i == n - 1) w = b.size.width - x;
    return NSMakeRect(x, 0, w, b.size.height);
}

- (NSRect)closeRectOfTab:(int)i
{
    NSRect r = [self rectOfTab:i];
    return NSMakeRect(r.origin.x + CLOSE_X, CLOSE_Y, CLOSE_SIZE, CLOSE_SIZE);
}

- (int)tabAtPoint:(NSPoint)p close:(BOOL *)inClose
{
    int i, n = [self count];
    *inClose = NO;
    for (i = 0; i < n; i++) {
        NSRect r = [self rectOfTab:i];
        if (p.x >= r.origin.x && p.x < NSMaxX(r) && p.y >= 0 && p.y < r.size.height) {
            *inClose = NSPointInRect(p, NSInsetRect([self closeRectOfTab:i], -1, -1));
            return i;
        }
    }
    return -1;
}

/* ------------------------------------------------------------------ mouse */

- (void)mouseDown:(NSEvent *)ev
{
    downTab = [self tabAtPoint:[self convertPoint:[ev locationInWindow] fromView:nil] close:&downClose];
}

/* A click is a mouse down and up on the same tab and the same part. The action can close the
   tab and take the bar out of the window, so the bar keeps itself until this event ends. */
- (void)mouseUp:(NSEvent *)ev
{
    BOOL close;
    int i = [self tabAtPoint:[self convertPoint:[ev locationInWindow] fromView:nil] close:&close];

    if (i < 0 || i != downTab || close != downClose) { downTab = -1; return; }
    downTab = -1;
    clickedTab = i;
    clickedClose = close;
    [[self retain] autorelease];
    [target tabBarClicked:self];
}

/* ------------------------------------------------------------------ drawing */

static void fill(float x, float y, float w, float h) { if (w > 0 && h > 0) PSrectfill(x, y, w, h); }

/* The X as in the title bar: two strokes of one black pixel with a dark grey pixel at each
   side (about 2 px wide), 7x7 black pixels inset 2 in the 11x11 box. The strokes are mirror
   images about the centre column, so they cross on one pixel and end on the same rows. */
- (void)drawCloseBox:(NSRect)c
{
    float x = c.origin.x, y = c.origin.y;
    int i, pass, d;

    NSDrawButton(c, c);
    for (pass = 0; pass < 2; pass++) {          /* the grey pixels first, then the black */
        PSsetgray(pass ? NSBlack : NSDarkGray);
        for (i = 0; i <= 6; i++) {
            float row = y + 8 - i;              /* from the top row of the X down */
            for (d = pass ? 0 : -1; d <= (pass ? 0 : 1); d += pass ? 1 : 2) {
                int a = 2 + i + d, b = 8 - i + d;   /* the two strokes, mirrored about column 5 */
                if (a >= 1 && a <= 8) PSrectfill(x + a, row, 1, 1);
                if (b >= 1 && b <= 8) PSrectfill(x + b, row, 1, 1);
            }
        }
    }
}

/* The label, cut at the end with "..." when it does not fit in w. */
- (void)drawLabel:(NSString *)s font:(NSFont *)font x:(float)x width:(float)w baseline:(float)base
{
    float sw;
    int k;

    if (w < 8) return;
    sw = [font widthOfString:s];
    if (sw > w) {
        for (k = [s length] - 1; k > 0; k--) {
            NSString *t = [[s substringToIndex:k] stringByAppendingString:@"..."];
            if ((sw = [font widthOfString:t]) <= w) break;
        }
        s = k > 0 ? [[s substringToIndex:k] stringByAppendingString:@"..."] : @"...";
        sw = [font widthOfString:s];
    }
    [font set];
    PSmoveto(x + (float)(int)((w - sw) / 2), base);
    PSshow([s lossyCString]);
}

- (void)drawRect:(NSRect)rect
{
    NSRect b = [self bounds];
    NSFont *plain = [NSFont systemFontOfSize:12.0], *bold = [NSFont boldSystemFontOfSize:12.0];
    int i, n = [self count], act = target ? [target activeTabIndex] : -1;
    float h = b.size.height, labelX, labelW;

    PSsetgray(NSDarkGray);
    fill(0, 0, b.size.width, h);
    for (i = 0; i < n; i++) {
        NTPaneTree *t = [target treeAtIndex:i];
        NSRect r = [self rectOfTab:i];
        float x = r.origin.x, w = r.size.width - 1;   /* 1 px of the bar between tabs */
        BOOL active = (i == act);

        if (!NSIntersectsRect(r, rect)) continue;
        if (active) {
            nt_term *term = [[[t activePane] session] term];
            unsigned int c = term ? nt_rgb(term, NT_COLOR_DEFAULT, nt_mode(term, NT_MODE_REVERSE)) : 0xFFFFFF;
            float rr = ((c >> 16) & 255) / 255.0, gg = ((c >> 8) & 255) / 255.0, bb = (c & 255) / 255.0;

            PSsetrgbcolor(rr, gg, bb);
            fill(x, 0, w, h);
            PSsetgray(NSWhite);
            fill(x, h - 1, w, 1);
            fill(x, 0, 1, h);
            PSsetgray(NSBlack);
            fill(x + w - 1, 0, 1, h);
            /* the label in black on a light background, else in white */
            PSsetgray(0.30 * rr + 0.59 * gg + 0.11 * bb > 0.5 ? NSBlack : NSWhite);
        } else {
            float top = h - INACTIVE_DROP;
            PSsetgray(NSLightGray);
            fill(x, 0, w, top);
            PSsetgray(NSWhite);
            fill(x, top - 1, w, 1);
            fill(x, 0, 1, top);
            PSsetgray(NSBlack);
            fill(x + w - 1, 0, 1, top);
            fill(x, 0, r.size.width, 1);   /* the bottom edge, under the gap too */
            PSsetgray(NSBlack);
        }
        labelX = x + CLOSE_X + CLOSE_SIZE + 4;
        labelW = x + w - 2 * MARK_X - labelX;
        /* baseline: centred in the face (the inactive face is 2 px lower) */
        [self drawLabel:NTUTF8String([t label], strlen([t label])) font:active ? bold : plain x:labelX width:labelW
            baseline:active ? 6 : 5];
        [self drawCloseBox:[self closeRectOfTab:i]];
        if ([t activity] && !active) {
            PSsetgray(NSBlack);
            PSnewpath();
            PSarc(x + w - MARK_X, CLOSE_Y + CLOSE_SIZE / 2, MARK_R, 0, 360);
            PSfill();
        }
    }
}

@end

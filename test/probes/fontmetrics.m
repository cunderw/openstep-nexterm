/*
 * fontmetrics - M4.0 probe P2. Prints the metrics of the fixed pitch fonts, so that a
 * font table (family, size, cell, baseline) can come from measured values.
 * For each face (Courier, Courier-Bold, Courier-Oblique, Courier-BoldOblique, Ohlfs) and
 * each size (9 10 11 12 13 14 16 18) it prints one line:
 *   FACE SIZE font=0|1 screen=0|1 adv=MAX/M sadv=MAX/M asc=A desc=D bbox=X,Y,W,H fixed=0|1
 *     [sasc=A sdesc=D sbbox=X,Y,W,H spt=P]   (only when there is a screen font)
 *     adv   the printer font: maximumAdvancement width / widthOfString:@"M"
 *     sadv  the same for [font screenFont] ("-" when there is no screen font)
 *     fixed isFixedPitch of the printer font
 *     sasc, sdesc, sbbox, spt  ascender, descender, bounding rect and pointSize of the screen font
 * Then the fonts of availableFonts with isFixedPitch.
 * Usage: fontmetrics   (start it with nxlaunch as the desktop user; it needs the window server)
 * Build: cc -O -Wall -o fontmetrics fontmetrics.m -framework AppKit -framework Foundation
 */
#import <AppKit/AppKit.h>
#include <stdio.h>

static void line(NSString *face, float size)
{
    NSFont *f = [NSFont fontWithName:face size:size];
    NSFont *s = [f screenFont];
    NSRect b, sb;

    printf("%-20s %4.1f font=%d screen=%d", [face cString], size, f != nil, s != nil);
    if (!f) { printf("\n"); return; }
    b = [f boundingRectForFont];
    printf(" adv=%.3f/%.3f", [f maximumAdvancement].width, [f widthOfString:@"M"]);
    if (s) printf(" sadv=%.3f/%.3f", [s maximumAdvancement].width, [s widthOfString:@"M"]);
    else printf(" sadv=-");
    printf(" asc=%.3f desc=%.3f bbox=%.2f,%.2f,%.2f,%.2f fixed=%d",
           [f ascender], [f descender], b.origin.x, b.origin.y, b.size.width, b.size.height, [f isFixedPitch]);
    if (s) {
        sb = [s boundingRectForFont];
        printf(" sasc=%.3f sdesc=%.3f sbbox=%.2f,%.2f,%.2f,%.2f spt=%.1f",
               [s ascender], [s descender], sb.origin.x, sb.origin.y, sb.size.width, sb.size.height, [s pointSize]);
    }
    printf("\n");
}

int main(int argc, char **argv)
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    static NSString *faces[] = { @"Courier", @"Courier-Bold", @"Courier-Oblique", @"Courier-BoldOblique", @"Ohlfs" };
    static float sizes[] = { 9, 10, 11, 12, 13, 14, 16, 18 };
    NSArray *all;
    int i, j;

    [NSApplication sharedApplication];
    for (i = 0; i < 5; i++)
        for (j = 0; j < 8; j++) line(faces[i], sizes[j]);
    all = [[NSFontManager sharedFontManager] availableFonts];
    printf("availableFonts: %d\n", (int)[all count]);
    for (i = 0; i < (int)[all count]; i++) {
        NSFont *f = [NSFont fontWithName:[all objectAtIndex:i] size:12];
        if (f && [f isFixedPitch]) printf("fixed: %s\n", [[all objectAtIndex:i] cString]);
    }
    printf("END\n");
    fflush(stdout);
    [pool release];
    return 0;
}

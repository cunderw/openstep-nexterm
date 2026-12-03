/*
 * NTTermViewInput.m: the input category of NTTermView: mouse, selection,
 * Copy and Paste, Services and file drag (M2.5 writes the bodies).
 */
#import "NTTermView.h"
#include <stdlib.h>

@implementation NTTermView (Input)

- (void)mouseDown:(NSEvent *)ev
{
    [[self window] makeKeyAndOrderFront:nil];
}

/* The M1 paste: no ESC in a paste, and the ?2004 markers around it. */
- (void)pasteString:(NSString *)str
{
    NSData *d;
    nt_term *t;
    const char *p, *e;
    char *s, *o;

    if (!session || !str) return;
    t = [session term];
    d = [str dataUsingEncoding:NSUTF8StringEncoding];
    if (!d) return;
    p = (const char *)[d bytes];
    e = p + [d length];
    s = (char *)malloc([d length] + 1);
    for (o = s; p < e; p++) if (*p != 27) *o++ = *p;   /* no ESC in a paste */
    if (nt_mode(t, NT_MODE_BRACKET_PASTE)) [session write:"\033[200~" length:6];
    [session write:s length:o - s];
    if (nt_mode(t, NT_MODE_BRACKET_PASTE)) [session write:"\033[201~" length:6];
    free(s);
}

- (void)insertFilenames:(NSArray *)names
{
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

- (void)copy:(id)sender
{
}

- (void)paste:(id)sender
{
}

- (void)selectAll:(id)sender
{
}

@end

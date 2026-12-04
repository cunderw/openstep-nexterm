/*
 * NTPaneTree.m: see NTPaneTree.h. M3.0: one pane, no split. M3.2 owns this file.
 */
#import "NTPaneTree.h"
#include <stdarg.h>
#include <stdio.h>
#include <string.h>

void NTLayoutPrintf(NSMutableData *d, const char *fmt, ...)
{
    char buf[1024];
    va_list ap;
    va_start(ap, fmt);
    vsprintf(buf, fmt, ap);
    va_end(ap);
    [d appendBytes:buf length:strlen(buf)];
}

void NTLayoutQuoted(NSMutableData *d, const char *s)
{
    [d appendBytes:"\"" length:1];
    for (; *s; s++) {
        if (*s == '"' || *s == '\\') [d appendBytes:"\\" length:1];
        [d appendBytes:s length:1];
    }
    [d appendBytes:"\"" length:1];
}

@implementation NTPaneTree

- (id)initWithPane:(NTPane *)p owner:(id)o
{
    [super init];
    owner = o;
    rootView = [p retain];
    panes = [[NSMutableArray alloc] initWithObjects:p, nil];
    activePane = p;
    frame = [p frame];
    return self;
}

- (void)dealloc
{
    [self teardown];
    [rootView release];
    [panes release];
    [super dealloc];
}

- (NSView *)rootView { return rootView; }
- (NTPane *)activePane { return activePane; }
- (int)paneCount { return [panes count]; }
- (NTPane *)paneAtIndex:(int)i { return [panes objectAtIndex:i]; }
- (BOOL)containsPane:(NTPane *)p { return [panes indexOfObjectIdenticalTo:p] != NSNotFound; }
- (NSRect)frame { return frame; }
- (BOOL)activity { return activity; }
- (void)setActivity:(BOOL)a { activity = a; }

- (void)setActivePane:(NTPane *)p
{
    if ([self containsPane:p]) activePane = p;
}

- (NTPane *)paneWithId:(int)n
{
    int i;
    for (i = 0; i < (int)[panes count]; i++)
        if ([[panes objectAtIndex:i] paneId] == n) return [panes objectAtIndex:i];
    return nil;
}

- (void)setFrame:(NSRect)f
{
    frame = f;
    [rootView setFrame:f];
}

- (NSSize)minSize
{
    return [NTPane sizeForCols:NT_MIN_COLS rows:NT_MIN_ROWS];
}

- (void)removePane:(NTPane *)p
{
    if (![self containsPane:p]) return;
    [[p retain] autorelease];
    [panes removeObjectIdenticalTo:p];
    if (rootView == (NSView *)p) {
        [rootView removeFromSuperview];
        [rootView release];
        rootView = nil;
    }
    activePane = [panes count] ? [panes objectAtIndex:0] : nil;
}

- (void)teardown
{
    NSArray *a = [NSArray arrayWithArray:panes];
    int i;
    for (i = 0; i < (int)[a count]; i++) [[a objectAtIndex:i] teardown];
}

- (const char *)title { return activePane ? [activePane title] : ""; }
- (const char *)label { return activePane ? [activePane label] : ""; }

/* "tree TAB EXPR": P<n> for a pane; V(a,b) side by side and H(a,b) stacked (M3.2). */
- (void)appendTree:(NSView *)v to:(NSMutableData *)d
{
    if ([v isKindOfClass:[NTPane class]]) NTLayoutPrintf(d, "P%d", [(NTPane *)v paneId]);
    else NTLayoutPrintf(d, "?");
}

/*
 * "pane P<n> tab TAB COLSxROWS at X,Y size WxH [active] [focus]": X,Y is the pane's top-left
 * in the window content view (top-left origin, pixels). The root view's frame is the tab
 * area in the content view, also for a hidden tab, so the sum works without the window.
 */
- (void)appendLayout:(NSMutableData *)d tab:(int)tab
{
    NSWindow *w = [owner window];
    float contentH = [[w contentView] frame].size.height;
    NSRect rf = [rootView frame], r;
    float top;
    int i;

    NTLayoutPrintf(d, "tree %d ", tab);
    if (rootView) [self appendTree:rootView to:d];
    NTLayoutPrintf(d, "\n");
    for (i = 0; i < (int)[panes count]; i++) {
        NTPane *p = [panes objectAtIndex:i];
        r = [p convertRect:[p bounds] toView:rootView];
        top = [rootView isFlipped] ? r.origin.y : rf.size.height - (r.origin.y + r.size.height);
        NTLayoutPrintf(d, "pane P%d tab %d %dx%d at %d,%d size %dx%d%s%s\n", [p paneId], tab,
            [p cols], [p rows], (int)(rf.origin.x + r.origin.x),
            (int)(contentH - (rf.origin.y + rf.size.height) + top),
            (int)r.size.width, (int)r.size.height, p == activePane ? " active" : "",
            [w isKeyWindow] && [w firstResponder] == (NSResponder *)[p view] ? " focus" : "");
    }
}

@end

/* ------------------------------------------------- pane actions (M3.2 stubs) */

@implementation NTWindowController (Panes)

- (void)splitVertically:(id)sender { NSBeep(); }
- (void)splitHorizontally:(id)sender { NSBeep(); }
- (void)selectNextPane:(id)sender { NSBeep(); }
- (void)selectPreviousPane:(id)sender { NSBeep(); }
- (BOOL)validatePaneMenuItem:(id)item { return YES; }

@end

/*
 * NTPaneTree.m: see NTPaneTree.h. The split tree of one tab, the split delegate, and the
 * pane actions of the window controller.
 *
 * Probe P3 (OPENSTEP 4.2, M3.2): dividerThickness is 8; NSSplitView is flipped;
 * adjustSubviews shares the room in proportion to the child sizes and keeps frames that
 * already fill it; a window resize calls splitView:resizeSubviewsWithOldSize: on each split;
 * a divider drag is a modal loop (timers stop) that calls constrainMinCoordinate at the
 * mouse down and sets the child frames once at the mouse up, unsnapped, then posts
 * did-resize; moving the first responder's view out of the window loses the first responder.
 */
#import "NTPaneTree.h"
#import "NTProfile.h"

/* ------------------------------------------------------------------ NTSplit */

/* A split with the fraction of its first child, and the first child length that the tree
   set last (so did-resize can tell a divider drag from the tree's own layout). */
@interface NTSplit : NSSplitView
{
@public
    float fraction;              /* first child length / (room - divider) */
    float lastFirst;             /* the first child length the tree set, -1 for none */
}
@end

@implementation NTSplit
- (id)initWithFrame:(NSRect)f
{
    [super initWithFrame:f];
    lastFirst = -1;
    return self;
}

/* The grey divider with its dimple, and a 1 px black line on each long edge: the grey
   scroller at the left edge of a pane must not run into it as one grey band. In a vertical
   split the second pane's scroller touches the divider; in a horizontal split the ends of
   the scrollers above and below do. */
- (void)drawDividerInRect:(NSRect)r
{
    [super drawDividerInRect:r];
    [[NSColor blackColor] set];
    if ([self isVertical]) {
        NSRectFill(NSMakeRect(r.origin.x, r.origin.y, 1, r.size.height));
        NSRectFill(NSMakeRect(NSMaxX(r) - 1, r.origin.y, 1, r.size.height));
    } else {
        NSRectFill(NSMakeRect(r.origin.x, r.origin.y, r.size.width, 1));
        NSRectFill(NSMakeRect(r.origin.x, NSMaxY(r) - 1, r.size.width, 1));
    }
}
@end

/* Sizes along one axis: vertical YES is the width (side by side), NO the height. */
static float lengthOf(NSRect r, BOOL vertical) { return vertical ? r.size.width : r.size.height; }

/* The cell of a new pane: the default profile's (NTProfile.h). */
static NSSize defaultCell(void)
{
    return [[[NTProfileStore sharedStore] defaultProfile] cellSize];
}

/* The cell along an axis of the first pane (tree order) of subtree v. */
static float cellLength(NSView *v, BOOL vertical)
{
    NSSize c;
    while (v && ![v isKindOfClass:[NTPane class]])
        v = [[v subviews] count] ? [[v subviews] objectAtIndex:0] : nil;
    c = v ? [(NTPane *)v cellSize] : defaultCell();
    return vertical ? c.width : c.height;
}

/* The smallest size of a subtree: every pane at NT_MIN_COLS x NT_MIN_ROWS. */
static NSSize minSizeOf(NSView *v)
{
    NSArray *a;
    NSSize s0, s1, s;
    float d;

    if ([v isKindOfClass:[NTPane class]]) return [(NTPane *)v sizeForCols:NT_MIN_COLS rows:NT_MIN_ROWS];
    if (![v isKindOfClass:[NTSplit class]] || [[v subviews] count] != 2)
        return [NTPane sizeForCols:NT_MIN_COLS rows:NT_MIN_ROWS cell:defaultCell()];
    a = [v subviews];
    d = [(NTSplit *)v dividerThickness];
    s0 = minSizeOf([a objectAtIndex:0]);
    s1 = minSizeOf([a objectAtIndex:1]);
    if ([(NTSplit *)v isVertical]) {
        s.width = s0.width + d + s1.width;
        s.height = s0.height > s1.height ? s0.height : s1.height;
    } else {
        s.width = s0.width > s1.width ? s0.width : s1.width;
        s.height = s0.height + d + s1.height;
    }
    return s;
}

/* The pixels of a subtree along an axis that are not cells: the scroller and its black line
   of a pane across (+[NTPane edgeWidth]), and the dividers and pane edges of a split along
   its own axis. A first child of fixed + k cells gives every pane in it whole cells along
   that axis. */
static float fixedOf(NSView *v, BOOL vertical)
{
    NSArray *a;
    float f0, f1;

    if (![v isKindOfClass:[NTSplit class]] || [[v subviews] count] != 2)
        return vertical ? [NTPane edgeWidth] : 0;
    a = [v subviews];
    f0 = fixedOf([a objectAtIndex:0], vertical);
    f1 = fixedOf([a objectAtIndex:1], vertical);
    if ([(NTSplit *)v isVertical] == vertical) return f0 + [(NTSplit *)v dividerThickness] + f1;
    return f0 > f1 ? f0 : f1;
}

/* ------------------------------------------------------------------ the tree */

@interface NTPaneTree (Private)
- (void)rebuildOrder;
- (void)releaseFirstResponderIn:(NSView *)v;
- (void)layoutSplit:(NTSplit *)s first:(float)want;
- (void)forgetDelegates:(NSView *)v;
- (NTPane *)firstPaneOf:(NSView *)v;
@end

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

- (void)setFrame:(NSRect)f
{
    frame = f;
    [rootView setFrame:f];
}

- (NSSize)minSize
{
    return rootView ? minSizeOf(rootView) : [NTPane sizeForCols:NT_MIN_COLS rows:NT_MIN_ROWS cell:defaultCell()];
}

/* panes in tree order: the first child before the second, depth first. */
- (void)collect:(NSView *)v into:(NSMutableArray *)a
{
    NSArray *sub;
    int i;

    if ([v isKindOfClass:[NTPane class]]) { [a addObject:v]; return; }
    sub = [v subviews];
    for (i = 0; i < (int)[sub count]; i++) [self collect:[sub objectAtIndex:i] into:a];
}

- (void)rebuildOrder
{
    NSMutableArray *a = [NSMutableArray array];
    if (rootView) [self collect:rootView into:a];
    [panes setArray:a];
}

- (NTPane *)firstPaneOf:(NSView *)v
{
    while (v && ![v isKindOfClass:[NTPane class]])
        v = [[v subviews] count] ? [[v subviews] objectAtIndex:0] : nil;
    return (NTPane *)v;
}

- (void)forgetDelegates:(NSView *)v
{
    NSArray *sub;
    int i;

    if (![v isKindOfClass:[NTSplit class]]) return;
    [(NTSplit *)v setDelegate:nil];
    sub = [v subviews];
    for (i = 0; i < (int)[sub count]; i++) [self forgetDelegates:[sub objectAtIndex:i]];
}

/* Rule 3: a term view that leaves the window (or moves to a new parent) must not stay the
   first responder, or it never gets -resignFirstResponder and keeps its focused cursor.
   v is the subtree that moves. Only a first responder inside it resigns: a pane that does
   not move keeps the focus (no focus out and in). The window takes it; the caller then makes
   the active pane's view the first responder. */
- (void)releaseFirstResponderIn:(NSView *)v
{
    NSWindow *w = [rootView window];
    id fr = w ? [w firstResponder] : nil;
    if (fr && [fr isKindOfClass:[NSView class]] && [(NSView *)fr isDescendantOf:v])
        [w makeFirstResponder:w];
}

- (void)redisplay
{
    if ([rootView window]) [[rootView window] display];
}

/*
 * Lay out split s: the first child takes want pixels along the split's axis, snapped to
 * its fixed pixels plus whole cells, within the minimum sizes of both children; the second
 * child takes the rest. The flipped split puts the first child at the top or the left.
 */
- (void)layoutSplit:(NTSplit *)s first:(float)want
{
    NSArray *a = [s subviews];
    NSView *c0, *c1;
    NSRect b = [s bounds];
    BOOL vert = [s isVertical];
    float d = [s dividerThickness], room = lengthOf(b, vert) - d, cell;
    float fixed, min0, min1, len;
    int k;

    if ([a count] != 2) return;
    c0 = [a objectAtIndex:0];
    c1 = [a objectAtIndex:1];
    cell = cellLength(c0, vert);   /* the first child snaps to its own cells */
    fixed = fixedOf(c0, vert);
    min0 = vert ? minSizeOf(c0).width : minSizeOf(c0).height;
    min1 = vert ? minSizeOf(c1).width : minSizeOf(c1).height;
    k = (int)((want - fixed) / cell + 0.5);
    if (k < 0) k = 0;
    len = fixed + k * cell;
    if (room - len < min1) {   /* the second child needs its minimum: fewer cells */
        k = (int)((room - min1 - fixed) / cell + 0.01);
        len = fixed + (k > 0 ? k : 0) * cell;
    }
    if (len < min0) len = min0;
    if (len > room) len = room;
    if (len < 0) len = 0;
    s->lastFirst = len;
    if (vert) {
        [c0 setFrame:NSMakeRect(0, 0, len, b.size.height)];
        [c1 setFrame:NSMakeRect(len + d, 0, room - len, b.size.height)];
    } else {
        [c0 setFrame:NSMakeRect(0, 0, b.size.width, len)];
        [c1 setFrame:NSMakeRect(0, len + d, b.size.width, room - len)];
    }
}

/* ------------------------------------------------------------ split delegate */

/* A window resize (or a new frame for this split): apply the kept fraction again. */
- (void)splitView:(NSSplitView *)sender resizeSubviewsWithOldSize:(NSSize)oldSize
{
    NTSplit *s = (NTSplit *)sender;
    float room = lengthOf([s bounds], [s isVertical]) - [s dividerThickness];

    if (![s isKindOfClass:[NTSplit class]]) { [sender adjustSubviews]; return; }
    [self layoutSplit:s first:s->fraction * room];
}

/* The divider drag stays where both children keep their minimum size. */
- (void)splitView:(NSSplitView *)sender constrainMinCoordinate:(float *)min
    maxCoordinate:(float *)max ofSubviewAt:(int)offset
{
    NSArray *a = [sender subviews];
    BOOL vert = [sender isVertical];
    NSSize m0, m1;

    if ([a count] != 2 || offset != 0) return;
    m0 = minSizeOf([a objectAtIndex:0]);
    m1 = minSizeOf([a objectAtIndex:1]);
    *min = vert ? m0.width : m0.height;
    *max = lengthOf([sender bounds], vert) - [sender dividerThickness] - (vert ? m1.width : m1.height);
    if (*max < *min) *max = *min;
}

/* After a divider drag (the frames are not the ones the tree set): snap the first child to
   whole cells and keep its new fraction. The tree's own layouts post this too; they match
   lastFirst and change nothing. */
- (void)splitViewDidResizeSubviews:(NSNotification *)n
{
    NTSplit *s = [n object];
    NSArray *a;
    BOOL vert;
    float len, room;

    if (![s isKindOfClass:[NTSplit class]] || [[s subviews] count] != 2) return;
    a = [s subviews];
    vert = [s isVertical];
    len = lengthOf([[a objectAtIndex:0] frame], vert);
    if (len == s->lastFirst) return;
    room = lengthOf([s bounds], vert) - [s dividerThickness];
    [self layoutSplit:s first:len];
    if (room > 0) s->fraction = s->lastFirst / room;
    [self redisplay];
}

/* ------------------------------------------------------------ split and collapse */

- (NTPane *)splitPane:(NTPane *)p vertical:(BOOL)vert
{
    NSRect f = [p frame];
    /* Owner question 4 (default: no): a split takes the default profile, not p's. */
    NSString *prof = [[NTProfileStore sharedStore] defaultProfileName];
    NSSize min, minP;
    NSView *parent = [p superview];
    NTSplit *s;
    NTPane *q;
    float d, room, len, fixed, min1, cell;
    int cells, k;

    if (![self containsPane:p]) return nil;
    min = [NTPane sizeForCols:NT_MIN_COLS rows:NT_MIN_ROWS cell:defaultCell()];   /* the new pane's cell */
    minP = [p sizeForCols:NT_MIN_COLS rows:NT_MIN_ROWS];
    cell = cellLength(p, vert);
    s = [[NTSplit alloc] initWithFrame:f];
    d = [s dividerThickness];
    if (lengthOf(f, vert) < (vert ? minP.width + min.width : minP.height + min.height) + d) {
        [s release];
        NSBeep();
        return nil;
    }
    /* The first child keeps half of p's cells (floor), the new pane takes the rest. */
    cells = vert ? [p cols] : [p rows];
    fixed = fixedOf(p, vert);
    len = fixed + (cells / 2) * cell;
    room = lengthOf(f, vert) - d;
    /* The clamp of -layoutSplit:first: before the new pane exists: it starts at its final
       size, never below NT_MIN_COLS or NT_MIN_ROWS for a moment. */
    min1 = vert ? min.width : min.height;
    if (room - len < min1) {
        k = (int)((room - min1 - fixed) / cell + 0.01);
        len = fixed + (k > 0 ? k : 0) * cell;
    }
    q = [owner makePaneWithFrame:vert ? NSMakeRect(0, 0, room - len, f.size.height)
                                      : NSMakeRect(0, 0, f.size.width, room - len) profile:prof];
    if (!q) { [s release]; return nil; }   /* no free pty: makePaneWithFrame: told the user */
    [s setVertical:vert];
    [s setDelegate:self];
    [self releaseFirstResponderIn:p];
    [[p retain] autorelease];
    if ((NSView *)p == rootView) {
        if (parent) [parent replaceSubview:p with:s];
        [rootView release];
        rootView = [s retain];
    } else
        [parent replaceSubview:p with:s];
    [s addSubview:p];
    [s addSubview:q];
    [s release];
    [self layoutSplit:s first:len];
    s->fraction = room > 0 ? s->lastFirst / room : 0.5;
    [s adjustSubviews];   /* keeps the frames: they fill the room */
    [self rebuildOrder];
    activePane = q;
    [self redisplay];
    return q;
}

- (void)removePane:(NTPane *)p
{
    NTSplit *s;
    NSView *other, *parent;
    NSRect f;
    BOOL wasActive = (p == activePane);

    if (![self containsPane:p]) return;
    [[p retain] autorelease];
    if (rootView == (NSView *)p) {
        [panes removeObjectIdenticalTo:p];
        [rootView removeFromSuperview];
        [rootView release];
        rootView = nil;
        activePane = nil;
        return;
    }
    /* The other child of p's split takes the split's frame and place. */
    s = (NTSplit *)[p superview];
    [self releaseFirstResponderIn:s];   /* p and the other child move */
    [[s retain] autorelease];
    [p removeFromSuperview];
    other = [[[s subviews] lastObject] retain];
    f = [s frame];
    parent = [s superview];
    [s setDelegate:nil];
    [other removeFromSuperview];
    if ((NSView *)s == rootView) {
        if (parent) [parent replaceSubview:s with:other];
        [rootView release];
        rootView = [other retain];
    } else
        [parent replaceSubview:s with:other];
    [other setFrame:f];
    [other release];
    [self rebuildOrder];
    if (wasActive || ![self containsPane:activePane]) activePane = [self firstPaneOf:other];
    [self redisplay];
}

- (void)teardown
{
    NSArray *a = [NSArray arrayWithArray:panes];
    int i;
    if (rootView) [self forgetDelegates:rootView];
    for (i = 0; i < (int)[a count]; i++) [[a objectAtIndex:i] teardown];
}

- (const char *)title { return activePane ? [activePane title] : ""; }
- (const char *)label { return activePane ? [activePane label] : ""; }

@end

/* ------------------------------------------------------------ pane actions */

@implementation NTWindowController (Panes)

- (void)splitActive:(BOOL)vert
{
    NTPaneTree *t = [self activeTree];
    NTPane *q = [t splitPane:[t activePane] vertical:vert];
    if (q) [window makeFirstResponder:[q view]];
}

- (void)splitVertically:(id)sender { [self splitActive:YES]; }
- (void)splitHorizontally:(id)sender { [self splitActive:NO]; }

/* The next (step 1) or previous (step -1) pane in tree order, round. */
- (void)movePane:(int)step
{
    NTPaneTree *t = [self activeTree];
    int n = [t paneCount], i;

    if (n < 2) { NSBeep(); return; }
    for (i = 0; i < n && [t paneAtIndex:i] != [t activePane]; i++)
        ;
    i = (i + step + n) % n;
    [t setActivePane:[t paneAtIndex:i]];
    [window makeFirstResponder:[[t paneAtIndex:i] view]];
}

- (void)selectNextPane:(id)sender { [self movePane:1]; }
- (void)selectPreviousPane:(id)sender { [self movePane:-1]; }
- (BOOL)validatePaneMenuItem:(id)item { return YES; }

@end

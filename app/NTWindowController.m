/*
 * NTWindowController.m: the window, its tabs and panes, title, bell, focus, resize in
 * cell steps, and the close paths (M3 plan, "Objects and ownership", rules 1 to 4).
 *
 * The window content view is a plain view with no autoresize. windowDidResize: sets the
 * frame of every tab's root view (hidden tabs too) to the tab area, so the pane sizes do
 * not depend on autoresize rounding.
 */
#import "NTWindowController.h"
#import "NTPane.h"
#import "NTPaneTree.h"
#import "NTTabBar.h"
#import "NTAlert.h"
#import "NTProfile.h"
#include <string.h>
#include <stdlib.h>

/* After a resize changed a hidden pane's cells, its program redraws (bash its prompt line,
   vim and top the screen). That output is no news: it sets no tab mark for this long. The
   redraw comes in well under a second; the margin is for a loaded TCG guest. A bell still
   sets the mark. */
#define QUIET_SECS 3.0

#define STYLE (NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask | NSResizableWindowMask)

static NSString *utf8String(const char *s)
{
    NSData *d = [NSData dataWithBytes:s length:strlen(s)];
    NSString *str = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    return str ? [str autorelease] : [NSString stringWithCString:s];
}

@interface NTWindowController (Private)
- (NSRect)tabArea;
- (BOOL)barShown;
- (NTPaneTree *)treeOfPane:(NTPane *)p;
- (int)paneTotal;
- (void)updateTitle;
- (void)retirePane:(NTPane *)p;
- (void)showActiveTab;
- (void)removeEndedPane:(NTPane *)p;
- (NSSize)screenContentForCols:(int)c rows:(int)r;
- (void)syncBar;
- (void)redrawBar;
- (void)dropTabAtIndex:(int)i;
- (void)closeTabAtIndex:(int)i;
@end

@implementation NTWindowController

- (id)initWithCols:(int)c rows:(int)r delegate:(id)d
{
    NSRect content, screen = [[NSScreen mainScreen] frame];
    NSView *box;
    NTPane *pane;
    NTPaneTree *tree;

    [super init];
    delegate = d;
    tabs = [[NSMutableArray alloc] init];
    content.origin = NSZeroPoint;
    content.size = [self screenContentForCols:c rows:r];   /* Columns x Rows, or less on the screen */
    window = [[NSWindow alloc] initWithContentRect:content styleMask:STYLE
        backing:NSBackingStoreBuffered defer:NO];
    [window setReleasedWhenClosed:NO];
    box = [[NSView alloc] initWithFrame:content];
    [box setAutoresizesSubviews:NO];
    [window setContentView:box];
    [box release];
    pane = [[NTPane alloc] initWithFrame:[self tabArea] owner:self paneId:++lastPaneId
        profile:[[NTProfileStore sharedStore] defaultProfileName]];
    if (!pane) { [self release]; return nil; }
    tree = [[NTPaneTree alloc] initWithPane:pane owner:self];
    [pane release];
    [tabs addObject:tree];
    [tree release];
    [box addSubview:[tree rootView]];
    [window setResizeIncrements:[pane cellSize]];
    [window setTitle:@"NeXTerm"];
    [window setDelegate:self];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(profileDidChange:)
        name:NTProfileDidChangeNotification object:nil];
    [window setFrameTopLeftPoint:NSMakePoint(80, screen.size.height - 60)];
    content = [window frame];   /* a tall or wide window moves up and left onto the screen */
    if (content.origin.y < 0) content.origin.y = 0;
    if (NSMaxX(content) > screen.size.width) content.origin.x = screen.size.width - content.size.width;
    if (content.origin.x < 0) content.origin.x = 0;
    [window setFrameOrigin:content.origin];
    [window makeFirstResponder:[pane view]];
    return self;
}

- (void)dealloc
{
    int i;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    for (i = 0; i < (int)[tabs count]; i++) [[tabs objectAtIndex:i] teardown];
    [window setDelegate:nil];
    [window release];
    [tabs release];
    [tabBar release];
    [super dealloc];
}

- (NSWindow *)window { return window; }
- (int)tabCount { return [tabs count]; }
- (int)activeTabIndex { return activeTab; }
- (NTPaneTree *)treeAtIndex:(int)i { return [tabs objectAtIndex:i]; }
- (NTPaneTree *)activeTree { return [tabs count] ? [tabs objectAtIndex:activeTab] : nil; }
- (NTPane *)activePane { return [[self activeTree] activePane]; }
- (NTSession *)session { return [[self activePane] session]; }
- (NTTermView *)view { return [[self activePane] view]; }

- (NTPane *)paneWithId:(int)n
{
    int i;
    NTPane *p;
    for (i = 0; i < (int)[tabs count]; i++)
        if ((p = [[tabs objectAtIndex:i] paneWithId:n])) return p;
    return nil;
}

- (NTPaneTree *)treeOfPane:(NTPane *)p
{
    int i;
    for (i = 0; i < (int)[tabs count]; i++)
        if ([[tabs objectAtIndex:i] containsPane:p]) return [tabs objectAtIndex:i];
    return nil;
}

- (int)paneTotal
{
    int i, n = 0;
    for (i = 0; i < (int)[tabs count]; i++) n += [[tabs objectAtIndex:i] paneCount];
    return n;
}

- (BOOL)barShown { return [tabs count] >= 2; }

/* The content view less the bar at the top. */
- (NSRect)tabArea
{
    NSRect b = [[window contentView] bounds];
    if ([self barShown]) b.size.height -= [NTTabBar barHeight];
    return b;
}

- (NSSize)contentSizeForCols:(int)c rows:(int)r
{
    NTPane *p = [self activePane];
    NSSize s = p ? [p sizeForCols:c rows:r]
                 : [NTPane sizeForCols:c rows:r cell:[[[NTProfileStore sharedStore] defaultProfile] cellSize]];
    if ([self barShown]) s.height += [NTTabBar barHeight];
    return s;
}

- (BOOL)start
{
    NSString *why = nil;
    if (![[self activePane] start:&why]) {
        [NTAlert alert:why];
        return NO;
    }
    [window makeKeyAndOrderFront:nil];
    return YES;
}

- (NTPane *)makePaneWithFrame:(NSRect)f
{
    return [self makePaneWithFrame:f profile:[[NTProfileStore sharedStore] defaultProfileName]];
}

- (NTPane *)makePaneWithFrame:(NSRect)f profile:(NSString *)name
{
    NTPane *p = [[NTPane alloc] initWithFrame:f owner:self paneId:lastPaneId + 1 profile:name];
    NSString *why = nil;

    if (!p || ![p start:&why]) {
        [p teardown];
        [p release];
        [NTAlert alert:why ? why : @"Cannot make a new pane."];
        return nil;
    }
    lastPaneId++;
    return [p autorelease];
}

/* The panes of tree t that run a program. */
static int runningIn(NTPaneTree *t)
{
    int j, n = 0;
    for (j = 0; j < [t paneCount]; j++)
        if ([[[t paneAtIndex:j] session] hasRunningJob]) n++;
    return n;
}

- (int)runningPaneCount
{
    int i, n = 0;
    for (i = 0; i < (int)[tabs count]; i++) n += runningIn([tabs objectAtIndex:i]);
    return n;
}

- (void)hangupAll
{
    int i, j;
    for (i = 0; i < (int)[tabs count]; i++) {
        NTPaneTree *t = [tabs objectAtIndex:i];
        for (j = 0; j < [t paneCount]; j++) [[[t paneAtIndex:j] session] hangup];
    }
}

/* ---------------------------------------------------------------- title */

- (void)updateTitle
{
    const char *t = [[self activeTree] title];
    [window setTitle:t && t[0] ? utf8String(t) : @"NeXTerm"];
}

/* ------------------------------------------------------------ pane notices */

- (void)pane:(NTPane *)p events:(unsigned int)ev
{
    NTPaneTree *t = [self treeOfPane:p];

    if ((ev & NT_EV_TITLE) && p == [self activePane]) [self updateTitle];
    if (ev & NT_EV_BELL) {   /* the bell mode of the pane's profile, read at each bell */
        NSString *mode = [self bellModeOfPane:p];
        if ([mode isEqualToString:@"flash"]) {
            if ([[p view] flash]) flashes++;   /* count a flash only when it shows */
        } else if (![mode isEqualToString:@"none"]) {
            beeps++;
            NSBeep();
        }
    }
    /* The tab mark: output or a bell in a tab that is not the active tab (no output mark in
       the quiet time after a resize of hidden panes). */
    if (t && t != [self activeTree] && ![t activity] && ((ev & NT_EV_BELL) || NTNow() >= quietUntil)) {
        [t setActivity:YES];
        [self redrawBar];
    } else if ((ev & NT_EV_TITLE) && t && p == [t activePane]) [self redrawBar];   /* the label */
    if ([delegate respondsToSelector:@selector(windowController:sessionDataArrived:)])
        [delegate windowController:self sessionDataArrived:[p session]];
}

/* Inside -[NTSession dataReady:]: nothing may be freed here (rule 2). The delayed perform
   retains the pane until removeEndedPane: has run. */
- (void)paneEnded:(NTPane *)p
{
    if ([delegate respondsToSelector:@selector(windowController:sessionEnded:)])
        [delegate windowController:self sessionEnded:[p session]];
    [self performSelector:@selector(removeEndedPane:) withObject:p afterDelay:0];
}

- (void)removeEndedPane:(NTPane *)p
{
    if (closing || [p isTornDown]) return;
    [self removePane:p];
}

/* The tab label is the active pane's title: the bar draws again (M3.3: after next-pane to a
   pane with another title, the bar kept the old label). */
- (void)paneBecameActive:(NTPane *)p
{
    NTPaneTree *t = [self treeOfPane:p];
    if (!t) return;
    [t setActivePane:p];
    if (t == [self activeTree]) {
        [self updateTitle];
        [window setResizeIncrements:[p cellSize]];   /* the active pane's cell */
    }
    [self redrawBar];
}

/* --------------------------------------------------------------- closing */

/* Tell the delegate about the shell of p, then tear p down. */
- (void)retirePane:(NTPane *)p
{
    if ([p isTornDown]) return;
    if ([delegate respondsToSelector:@selector(windowController:closedPid:fd:)])
        [delegate windowController:self closedPid:[[p session] pid] fd:[[p session] masterFd]];
    [p teardown];
}

/* Show the active tab: its root view in the tab area, its active pane the first responder. */
- (void)showActiveTab
{
    NTPaneTree *t = [self activeTree];
    if (!t) return;
    [t setFrame:[self tabArea]];
    [[window contentView] addSubview:[t rootView]];
    [t setActivity:NO];
    [window makeFirstResponder:[[t activePane] view]];
    [window setResizeIncrements:[[t activePane] cellSize]];
    [self updateTitle];
    [window display];   /* every view, the bar too: the root view's cells draw in full */
}

- (void)removePane:(NTPane *)p
{
    NTPaneTree *t = [self treeOfPane:p];
    int i;

    if (!t || closing) return;
    if ([self paneTotal] == 1) {   /* the last pane closes the window */
        [window performClose:nil];
        return;
    }
    [[p retain] autorelease];
    /* The window does not retain its first responder (rule 3). */
    if ([window firstResponder] == (NSResponder *)[p view]) [window makeFirstResponder:window];
    [self retirePane:p];
    [t removePane:p];
    if ([t paneCount] > 0) {
        if (t == [self activeTree]) [window makeFirstResponder:[[t activePane] view]];
        else [self redrawBar];   /* a hidden tab's active pane, so its label, may have changed */
        return;
    }
    /* The tab is empty (its root view left the window): drop it. */
    i = [tabs indexOfObjectIdenticalTo:t];
    [[t retain] autorelease];
    [self dropTabAtIndex:i];
}

/*
 * Close the active pane; the last pane closes the window (windowShouldClose: asks). The
 * confirm may run a modal panel: during it a shell may exit and its pane go, so the pane
 * is retained and looked up again after the answer.
 */
- (void)closeActive:(id)sender
{
    NTPane *p = [self activePane];

    if (!p || closing) return;
    if ([self paneTotal] == 1) {
        [window performClose:nil];
        return;
    }
    if ([[p session] hasRunningJob]) {
        [[self retain] autorelease];
        [[p retain] autorelease];
        if (![NTAlert confirmPanes:1 question:@"Close it?" button:@"Close"]) return;
        if (closing || [p isTornDown] || ![self treeOfPane:p]) return;
        confirmed = YES;   /* p may be the last pane now: no second confirm */
    }
    [self removePane:p];
    confirmed = NO;
}

/* Close box, Command-W, the last pane or tab, the hook's close verb. */
- (BOOL)windowShouldClose:(id)sender
{
    int n;

    if (closing) return YES;
    if (!confirmed && (n = [self runningPaneCount]) > 0) {
        [[self retain] autorelease];
        if (![NTAlert confirmPanes:n question:@"Close the window?" button:@"Close"]) return NO;
        if (closing) return YES;
    }
    closing = YES;
    [self hangupAll];
    return YES;
}

/* Rule 4: tear down every pane of every tab, then tell the delegate. */
- (void)windowWillClose:(NSNotification *)n
{
    NSArray *a = [NSArray arrayWithArray:tabs];
    int i, j;

    closing = YES;
    [tabBar setTarget:nil];
    for (i = 0; i < (int)[a count]; i++) {
        NTPaneTree *t = [a objectAtIndex:i];
        for (j = 0; j < [t paneCount]; j++) [self retirePane:[t paneAtIndex:j]];
        [t teardown];
    }
    if ([delegate respondsToSelector:@selector(windowControllerDidClose:)])
        [delegate windowControllerDidClose:self];
}

/* ------------------------------------------------------------------ resize */

- (NSSize)windowWillResize:(NSWindow *)w toSize:(NSSize)frameSize
{
    NSSize cell = [[self activePane] cellSize], min = NSZeroSize, m;   /* the active pane's cell */
    NSRect f = NSMakeRect(0, 0, frameSize.width, frameSize.height);
    NSRect c = [NSWindow contentRectForFrameRect:f styleMask:STYLE];
    float sw = [NSScroller scrollerWidth], bar = [self barShown] ? [NTTabBar barHeight] : 0;
    int i, cols, rows;

    for (i = 0; i < (int)[tabs count]; i++) {
        m = [[tabs objectAtIndex:i] minSize];
        if (m.width > min.width) min.width = m.width;
        if (m.height > min.height) min.height = m.height;
    }
    if ([[self activeTree] paneCount] <= 1) {   /* one pane: snap to whole cells */
        cols = (int)((c.size.width - sw) / cell.width + 0.5);
        rows = (int)((c.size.height - bar) / cell.height + 0.5);
        if (cols < NT_MIN_COLS) cols = NT_MIN_COLS;
        if (rows < NT_MIN_ROWS) rows = NT_MIN_ROWS;
        c.size = [self contentSizeForCols:cols rows:rows];
    }
    if (c.size.width < min.width) c.size.width = min.width;
    if (c.size.height - bar < min.height) c.size.height = min.height + bar;
    return [NSWindow frameRectForContentRect:c styleMask:STYLE].size;
}

/* Display when the cells of ANY pane in the window (the active tab) changed: with splits a
   resize can change one pane and not the active one. */
- (void)windowDidResize:(NSNotification *)n
{
    NTPaneTree *t = [self activeTree];
    int i, np = [t paneCount], *was = (int *)malloc(sizeof(int) * 2 * (np + 1)), changed = 0;
    NSRect area = [self tabArea];

    for (i = 0; i < np; i++) { was[2 * i] = [[t paneAtIndex:i] cols]; was[2 * i + 1] = [[t paneAtIndex:i] rows]; }
    for (i = 0; i < (int)[tabs count]; i++) {
        NTPaneTree *h = [tabs objectAtIndex:i];
        int j, hidden = (h != t), n = [h paneCount], *hw = 0, quiet = 0;
        /* A hidden pane whose cells change redraws: start the quiet time (QUIET_SECS). */
        if (hidden && n > 0) {
            hw = (int *)malloc(sizeof(int) * 2 * n);
            for (j = 0; j < n; j++) { hw[2 * j] = [[h paneAtIndex:j] cols]; hw[2 * j + 1] = [[h paneAtIndex:j] rows]; }
        }
        [h setFrame:area];
        if (hw) {
            for (j = 0; j < n && j < [h paneCount]; j++)
                if ([[h paneAtIndex:j] cols] != hw[2 * j] || [[h paneAtIndex:j] rows] != hw[2 * j + 1]) quiet = 1;
            free(hw);
        }
        if (quiet) quietUntil = NTNow() + QUIET_SECS;
    }
    if ([tabBar superview])
        [tabBar setFrame:NSMakeRect(0, area.size.height, area.size.width, [NTTabBar barHeight])];
    /* The tree object and its panes are the same: setFrame: adds and drops no pane. */
    for (i = 0; i < np && i < [t paneCount]; i++)
        if ([[t paneAtIndex:i] cols] != was[2 * i] || [[t paneAtIndex:i] rows] != was[2 * i + 1]) changed = 1;
    free(was);
    if (changed) [window display];
}

- (void)setCols:(int)c rows:(int)r
{
    [window setContentSize:[self contentSizeForCols:c rows:r]];
    [self windowDidResize:nil];
}

/* ------------------------------------------------------------ focus */

/* The first responder is the active pane's view; it is focused while the window is key. */
- (void)windowDidBecomeKey:(NSNotification *)n
{
    id f = [window firstResponder];
    if ([f isKindOfClass:[NTTermView class]]) [f setFocused:YES];
}

- (void)windowDidResignKey:(NSNotification *)n
{
    id f = [window firstResponder];
    if ([f isKindOfClass:[NTTermView class]]) [f setFocused:NO];
}

/* ------------------------------------------------------------ layout dump */

- (void)appendLayout:(NSMutableData *)d windowIndex:(int)wi
{
    NSSize cs = [[window contentView] frame].size;
    const char *title = [[self activeTree] title];
    int i;

    NTLayoutPrintf(d, "window %d %s tabs %d active %d bar %s content %dx%d title ", wi,
        [window isKeyWindow] ? "key" : "nokey", (int)[tabs count], activeTab,
        [self barShown] ? "yes" : "no", (int)cs.width, (int)cs.height);
    NTLayoutQuoted(d, title && title[0] ? title : "NeXTerm");
    NTLayoutPrintf(d, "\n");
    for (i = 0; i < (int)[tabs count]; i++) {
        NTPaneTree *t = [tabs objectAtIndex:i];
        NTLayoutPrintf(d, "tab %d panes %d active P%d mark %s label ", i, [t paneCount],
            [[t activePane] paneId], [t activity] ? "yes" : "no");
        NTLayoutQuoted(d, [t label]);
        NTLayoutPrintf(d, "\n");
        [t appendLayout:d tab:i];
    }
}

/* ------------------------------------------------------------ tabs (M3.1) */

/*
 * The bar is in the window when the window has two or more tabs. When it comes or goes, the
 * window grows or shrinks by the bar height and keeps its top edge, so the tab area keeps its
 * size and no pane changes its rows. Call this after every change of the tab count and before
 * any tree gets a new frame: a tree frame set between the two would resize the panes twice.
 */
- (void)syncBar
{
    BOOL want = [self barShown], have = [tabBar superview] != nil;
    float h = [NTTabBar barHeight];
    NSRect f;

    if (want == have) return;
    if (!tabBar) {
        tabBar = [[NTTabBar alloc] initWithFrame:NSMakeRect(0, 0, 10, h)];
        [tabBar setTarget:self];
    }
    f = [window frame];
    if (want) {
        f.origin.y -= h;
        f.size.height += h;
        [window setFrame:f display:NO];
        [[window contentView] addSubview:tabBar];
    } else {
        [tabBar removeFromSuperview];
        f.origin.y += h;
        f.size.height -= h;
        [window setFrame:f display:NO];
    }
    [self windowDidResize:nil];   /* the bar and every tree get their frames */
    [window display];             /* the panes moved by the bar height */
}

- (void)redrawBar
{
    if (![tabBar superview] || ![window isVisible]) return;
    [tabBar display];
    [window flushWindow];
}

/* Drop tab i from the list. Its root view is out of the window and its panes are torn down. */
- (void)dropTabAtIndex:(int)i
{
    BOOL wasActive = (i == activeTab);

    [tabs removeObjectAtIndex:i];
    if (i < activeTab) activeTab--;
    else if (wasActive && activeTab >= (int)[tabs count]) activeTab = [tabs count] - 1;
    [self syncBar];
    if (wasActive) [self showActiveTab];
    else [self redrawBar];
}

/* Close every pane of tab i (closeTab: asked first). The last tab closes the window. */
- (void)closeTabAtIndex:(int)i
{
    NTPaneTree *t;
    int j;

    if (closing || i < 0 || i >= (int)[tabs count]) return;
    if ([tabs count] == 1) {
        [window performClose:nil];
        return;
    }
    t = [[[tabs objectAtIndex:i] retain] autorelease];
    /* The window does not retain its first responder (rule 3). */
    if (i == activeTab) [window makeFirstResponder:window];
    [[t rootView] removeFromSuperview];
    for (j = 0; j < [t paneCount]; j++) [self retirePane:[t paneAtIndex:j]];
    [t teardown];
    [self dropTabAtIndex:i];
}

/* A new tab with one pane that fills the tab area, after the last tab; it becomes the active
   tab. The pane takes profile name and floors to its cells in the tab area. */
- (BOOL)newTabWithProfileNamed:(NSString *)name
{
    NTPane *p;
    NTPaneTree *t;

    if (closing) return NO;
    /* With one tab the tab area grows by the bar later; its size stays. */
    p = [self makePaneWithFrame:NSMakeRect(0, 0, [self tabArea].size.width, [self tabArea].size.height) profile:name];
    if (!p) return NO;
    t = [[NTPaneTree alloc] initWithPane:p owner:self];
    [tabs addObject:t];
    [t release];
    [self syncBar];
    [self selectTabAtIndex:[tabs count] - 1];
    return YES;
}

- (void)newTab:(id)sender
{
    [self newTabWithProfileNamed:[[NTProfileStore sharedStore] defaultProfileName]];
}

- (void)selectNextTab:(id)sender
{
    int n = [tabs count];
    if (n < 2) { NSBeep(); return; }
    [self selectTabAtIndex:(activeTab + 1) % n];
}

- (void)selectPreviousTab:(id)sender
{
    int n = [tabs count];
    if (n < 2) { NSBeep(); return; }
    [self selectTabAtIndex:(activeTab + n - 1) % n];
}

/* The tab bar's close box gives its clicked tab; any other sender closes the active tab.
   The last tab closes the window (windowShouldClose: asks). The tab is looked up again
   after a modal confirm (a tab may have gone during it). */
- (void)closeTab:(id)sender
{
    int i = sender == tabBar ? [tabBar clickedTab] : activeTab, n;
    NTPaneTree *t;

    if (closing || i < 0 || i >= (int)[tabs count]) return;
    if ([tabs count] == 1) {
        [window performClose:nil];
        return;
    }
    t = [tabs objectAtIndex:i];
    if ((n = runningIn(t)) > 0) {
        [[self retain] autorelease];
        [[t retain] autorelease];
        if (![NTAlert confirmPanes:n question:@"Close the tab?" button:@"Close"]) return;
        i = [tabs indexOfObjectIdenticalTo:t];
        if (closing || i == (int)NSNotFound) return;
        confirmed = YES;   /* t may be the last tab now: no second confirm */
    }
    [self closeTabAtIndex:i];
    confirmed = NO;
}

- (void)tabBarClicked:(id)sender
{
    if ([sender clickedClose]) [self closeTab:sender];
    else [self selectTabAtIndex:[sender clickedTab]];
}

- (void)selectTabAtIndex:(int)i
{
    NTPaneTree *old = [self activeTree];
    id f = [window firstResponder];

    if (closing || i < 0 || i >= (int)[tabs count] || i == activeTab) return;
    if ([f isKindOfClass:[NTTermView class]] && [[f superview] isKindOfClass:[NTPane class]] &&
        [old containsPane:(NTPane *)[f superview]])
        [window makeFirstResponder:window];
    [[old rootView] removeFromSuperview];
    activeTab = i;
    [self showActiveTab];
}

/* ------------------------------------------------------------ profiles */

/* The content size of one pane of c x r cells of the active pane (the default profile's cell
   before the first pane), with fewer cells while the window frame does not fit on the screen. */
- (NSSize)screenContentForCols:(int)c rows:(int)r
{
    NSRect sc = [[NSScreen mainScreen] frame], nf;
    NSSize cs;

    for (;;) {
        cs = [self contentSizeForCols:c rows:r];
        nf = [NSWindow frameRectForContentRect:NSMakeRect(0, 0, cs.width, cs.height) styleMask:STYLE];
        if (nf.size.width > sc.size.width && c > NT_MIN_COLS) c--;
        else if (nf.size.height > sc.size.height && r > NT_MIN_ROWS) r--;
        else return cs;
    }
}

- (void)fitCols:(int)c rows:(int)r
{
    NSRect f = [window frame], sc = [[NSScreen mainScreen] frame], nf;
    NSSize cs = [self screenContentForCols:c rows:r], m;
    float top = NSMaxY(f), bar = [self barShown] ? [NTTabBar barHeight] : 0;
    int i;

    /* Every tab keeps its panes at NT_MIN_COLS x NT_MIN_ROWS or more, as windowWillResize:. */
    for (i = 0; i < (int)[tabs count]; i++) {
        m = [[tabs objectAtIndex:i] minSize];
        if (cs.width < m.width) cs.width = m.width;
        if (cs.height - bar < m.height) cs.height = m.height + bar;
    }
    nf = [NSWindow frameRectForContentRect:NSMakeRect(0, 0, cs.width, cs.height) styleMask:STYLE];
    nf.origin.x = f.origin.x;
    nf.origin.y = top - nf.size.height;
    if (NSMaxX(nf) > sc.size.width) nf.origin.x = sc.size.width - nf.size.width;
    if (nf.origin.x < 0) nf.origin.x = 0;
    if (nf.origin.y < 0) nf.origin.y = 0;
    [window setFrame:nf display:NO];
    [self windowDidResize:nil];
}

/* The plan, "How an open session takes a change". Every affected pane takes its new values
   (and its new cell) first; then one layout pass, so no pane resizes twice. */
- (void)profileDidChange:(NSNotification *)n
{
    NSDictionary *info = [n userInfo];
    NSString *change = [info objectForKey:@"Change"], *name = [info objectForKey:@"Name"];
    NTProfileStore *st = [NTProfileStore sharedStore];
    NSArray *keys = nil;
    NSMutableArray *changed = [NSMutableArray array];   /* panes whose cell changed */
    NTPaneTree *at = [self activeTree];
    NTPane *one = nil;
    int i, j, oc = 0, orow = 0;
    BOOL all = NO;

    if (closing || !at) return;
    if ([change isEqualToString:@"rename"]) {
        NSString *old = [info objectForKey:@"OldName"];
        for (i = 0; i < (int)[tabs count]; i++)
            for (j = 0; j < [[tabs objectAtIndex:i] paneCount]; j++) {
                NTPane *p = [[tabs objectAtIndex:i] paneAtIndex:j];
                if ([[p profileName] isEqualToString:old]) [p setProfileName:name];
            }
        return;
    }
    if ([change isEqualToString:@"set"]) keys = [info objectForKey:@"Keys"];
    else if ([change isEqualToString:@"reset"] || [change isEqualToString:@"reload"]) all = YES;
    else if (![change isEqualToString:@"delete"]) return;   /* new, default: no open pane changes */
    for (i = 0; i < (int)[tabs count]; i++) {
        NTPaneTree *t = [tabs objectAtIndex:i];
        for (j = 0; j < [t paneCount]; j++) {
            NTPane *p = [t paneAtIndex:j];
            BOOL hit = all;
            if (![st profileNamed:[p profileName]]) {   /* deleted: the default profile */
                [p setProfileName:[st defaultProfileName]];
                hit = YES;
            } else if (keys && [[p profileName] isEqualToString:name])
                hit = YES;
            if (!hit) continue;
            if (t == at && [t paneCount] == 1) { oc = [p cols]; orow = [p rows]; }   /* before the new cell */
            if ([p applyProfileKeys:keys]) {
                [changed addObject:p];
                if (t == at && [t paneCount] == 1) one = p;
            }
        }
    }
    if ([changed count] == 0) return;
    /* A one-pane active tab keeps cols x rows: the window takes the new cell size. Its
       windowDidResize: gives every tab the new tab area (hidden panes floor in it). */
    if (one) [self fitCols:oc rows:orow];
    /* Every other changed pane keeps its pixels and floors to its new cell. A hidden pane
       whose cells change redraws: no tab mark for that (QUIET_SECS). */
    for (i = 0; i < (int)[changed count]; i++) {
        NTPane *p = [changed objectAtIndex:i];
        int c = [p cols], r = [p rows];
        [p layoutCells];
        if (([p cols] != c || [p rows] != r) && [self treeOfPane:p] != at) quietUntil = NTNow() + QUIET_SECS;
    }
    [window setResizeIncrements:[[self activePane] cellSize]];
    if ([window isVisible]) [window display];
}

- (NSString *)bellModeOfPane:(NTPane *)p { return [[p profile] bell]; }
- (int)beepCount { return beeps; }
- (int)flashCount { return flashes; }

/* Shell > New Tab with Profile > NAME: the item title is the profile name. */
- (void)newTabWithProfile:(id)sender
{
    NSString *name = [sender respondsToSelector:@selector(title)] ? [(id <NSMenuItem>)sender title] : nil;
    if (!name || ![[NTProfileStore sharedStore] profileNamed:name]) { NSBeep(); return; }
    [self newTabWithProfileNamed:name];
}

/* Menu items: the pane items ask the pane code (NTPaneTree.m). Next and Previous Tab stay
   enabled with one tab (the action beeps), as every other item. */
- (BOOL)validateMenuItem:(id <NSMenuItem>)item
{
    SEL a = [item action];
    if (a == @selector(splitVertically:) || a == @selector(splitHorizontally:) ||
        a == @selector(selectNextPane:) || a == @selector(selectPreviousPane:))
        return [self validatePaneMenuItem:item];
    return YES;
}

@end

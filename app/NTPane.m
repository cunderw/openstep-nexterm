/*
 * NTPane.m: see NTPane.h.
 */
#import "NTPane.h"
#import "NTProfile.h"
#import <AppKit/psops.h>
#include <pwd.h>
#include <string.h>
#include <libc.h>

@interface NTPane (Private)
- (void)setLabelName;
@end

@implementation NTPane

+ (float)edgeWidth
{
    return [NSScroller scrollerWidth] + 1;
}

+ (NSSize)sizeForCols:(int)c rows:(int)r cell:(NSSize)cell
{
    return NSMakeSize(c * cell.width + [NTPane edgeWidth], r * cell.height);
}

- (NSSize)sizeForCols:(int)c rows:(int)r
{
    return [NTPane sizeForCols:c rows:r cell:[view cellSize]];
}

- (NSSize)cellSize { return [view cellSize]; }

/* Cells of size cell that fit size sz. The epsilon absorbs float error (an autoresize once
   gave 799.99). */
static void cellsFor(NSSize sz, NSSize cell, int *c, int *r)
{
    *c = (int)((sz.width - [NTPane edgeWidth]) / cell.width + 0.01);
    *r = (int)(sz.height / cell.height + 0.01);
    if (*c < 1) *c = 1;
    if (*r < 1) *r = 1;
}

- (id)initWithFrame:(NSRect)f owner:(id)o profile:(NSString *)name
{
    NTProfile *prof = [[NTProfileStore sharedStore] profileNamed:name];
    const NTFontRow *row;
    int c, r;

    if (!prof) prof = [[NTProfileStore sharedStore] defaultProfile];
    row = [prof fontRow];
    [super initWithFrame:f];
    owner = o;
    profileName = [[prof name] copy];
    cellsFor(f.size, NSMakeSize(row->cw, row->ch), &c, &r);
    session = [[NTSession alloc] initWithCols:c rows:r client:self];
    if (!session) { [self release]; return nil; }
    view = [[NTTermView alloc] initWithSession:session];
    /* Every value of the profile (not on screen yet: nothing draws). Classic and Courier 13
       (the Default profile) are the view's and the core's own start values. */
    [self applyProfileKeys:nil];
    [self setLabelName];
    scroller = [[NSScroller alloc] initWithFrame:NSMakeRect(0, 0, [NSScroller scrollerWidth], f.size.height)];
    [self setAutoresizesSubviews:NO];
    [self addSubview:view];
    [self addSubview:scroller];
    [view setScroller:scroller];
    [self setFrameSize:f.size];   /* places the view and the scroller */
    return self;
}

- (void)dealloc
{
    [self teardown];
    [scroller release];
    [view release];
    [session release];
    [profileName release];
    [super dealloc];
}

/* The label with no title: the base name of the login shell, or of the first word of the
   profile's Command (what -start: runs). */
- (void)setLabelName
{
    NSString *cmd = [[self profile] command];
    const char *s, *b, *e;
    int n;

    if ([cmd length] > 0) s = [cmd cString];
    else {
        struct passwd *pw = getpwuid(getuid());
        s = (pw && pw->pw_shell && pw->pw_shell[0]) ? pw->pw_shell : "/bin/sh";
    }
    while (*s == ' ' || *s == '\t') s++;
    for (e = s; *e && *e != ' ' && *e != '\t'; e++) ;
    for (b = e; b > s && b[-1] != '/'; b--) ;
    n = e - b < (int)sizeof(labelName) - 1 ? e - b : (int)sizeof(labelName) - 1;
    memcpy(labelName, b, n);
    labelName[n] = 0;
}

- (BOOL)start:(NSString **)why
{
    NTProfile *prof = [self profile];
    [self setLabelName];
    return [session start:why command:[prof command] term:[prof term]];
}
- (NTSession *)session { return session; }
- (NTTermView *)view { return view; }
- (int)cols { return nt_cols([session term]); }
- (int)rows { return nt_rows([session term]); }
- (BOOL)isTornDown { return tornDown; }
- (NSString *)profileName { return profileName; }
- (void)setProfileName:(NSString *)name { [profileName autorelease]; profileName = [name copy]; }

- (id)profile
{
    NTProfile *p = [[NTProfileStore sharedStore] profileNamed:profileName];
    return p ? p : [[NTProfileStore sharedStore] defaultProfile];
}

- (BOOL)applyProfileChange:(NSDictionary *)info
{
    return [self applyProfileKeys:[info objectForKey:@"Keys"]];
}

static BOOL wants(NSArray *keys, NSString *k) { return !keys || [keys containsObject:k]; }

- (BOOL)applyProfileKeys:(NSArray *)keys
{
    NTProfile *prof = [self profile];
    nt_term *t = [session term];
    BOOL cellChanged = NO, redraw = NO;

    if (tornDown) return NO;
    if (wants(keys, @"Font") || wants(keys, @"FontSize")) {
        const NTFontRow *row = [prof fontRow];
        NSSize old = [view cellSize];
        NSString *fam = [NSString stringWithCString:row->family];
        if (![fam isEqualToString:[view fontFamily]] || [view fontSize] != row->size ||
            old.width != row->cw || old.height != row->ch || [view baseline] != row->base) {
            [view setFontFamily:fam size:row->size cell:NSMakeSize(row->cw, row->ch) baseline:row->base];
            cellChanged = old.width != row->cw || old.height != row->ch;
            redraw = YES;
        }
    }
    if (wants(keys, @"Theme") || wants(keys, @"Colors")) {
        nt_theme th;
        [prof getTheme:&th];
        nt_theme_apply(t, &th);   /* marks every row dirty, sets no event */
        [view setSelection:th.selection selectionText:th.selection_text cursorText:th.cursor_text];
        redraw = YES;
    }
    if (wants(keys, @"CursorShape") || wants(keys, @"CursorBlink")) {
        nt_set_cursor_default(t, [prof cursorShape], [prof cursorBlink]);
        if (!redraw) [view cursorDefaultChanged];
    }
    if (wants(keys, @"Scrollback") && [prof scrollback] != nt_history_limit(t)) {
        nt_set_history(t, [prof scrollback]);
        [view historyChanged];
    }
    if (wants(keys, @"AltIsMeta")) [view setAltIsMeta:[prof altIsMeta]];
    /* The margin and every cell in the new colours or font, now: a theme change sets no core
       event, so nothing else would draw the margin. A cell change draws after the caller's
       layout (the window displays). Hidden tabs draw when they show. */
    if (redraw && !cellChanged) {
        if ([self window] && [[self window] isVisible]) {
            [self display];
            [[self window] flushWindow];
        } else
            [self setNeedsDisplay:YES];
    }
    return cellChanged;
}
- (BOOL)isOpaque { return YES; }

- (const char *)title { return nt_title([session term]); }

- (const char *)label
{
    const char *t = [self title];
    return t[0] ? t : labelName;
}

- (void)teardown
{
    if (tornDown) return;
    tornDown = YES;
    [view detach];       /* stops the blink and frame timers, forgets the anchor */
    [session close];     /* stops the flush timer, forgets this client, hangs up, closes, reaps */
}

/* ------------------------------------------------------------------ layout */

- (void)layoutCells
{
    NSSize sz = [self frame].size, cell = [view cellSize];
    float sw = [NSScroller scrollerWidth];
    int c, r;

    cellsFor(sz, cell, &c, &r);
    [view setFrame:NSMakeRect(sw + 1, sz.height - r * cell.height, c * cell.width, r * cell.height)];
    [scroller setFrame:NSMakeRect(0, 0, sw, sz.height)];
    if (!tornDown && (c != nt_cols([session term]) || r != nt_rows([session term]))) {
        [session resizeCols:c rows:r];   /* TIOCSWINSZ: SIGWINCH to the foreground group */
        [view setNeedsDisplay:YES];
    }
    [self setNeedsDisplay:YES];
}

- (void)setFrameSize:(NSSize)sz
{
    [super setFrameSize:sz];
    [self layoutCells];
}

- (void)setFrame:(NSRect)f
{
    NSSize was = [self frame].size;
    [super setFrame:f];
    if (was.width != f.size.width || was.height != f.size.height) [self layoutCells];
}

/* The black line between the scroller and the cells, and the margin right of the cells (to
   the pane edge) and below them, in the default background. The scroller covers the left
   edge. */
- (void)drawRect:(NSRect)rect
{
    NSRect b = [self bounds], v = [view frame], m;
    nt_term *t = [session term];
    unsigned int c = nt_rgb(t, NT_COLOR_DEFAULT, nt_mode(t, NT_MODE_REVERSE));

    PSsetgray(NSBlack);
    m = NSIntersectionRect(rect, NSMakeRect(v.origin.x - 1, 0, 1, b.size.height));
    if (m.size.width > 0 && m.size.height > 0) PSrectfill(m.origin.x, m.origin.y, m.size.width, m.size.height);
    PSsetrgbcolor(((c >> 16) & 255) / 255.0, ((c >> 8) & 255) / 255.0, (c & 255) / 255.0);
    m = NSIntersectionRect(rect, NSMakeRect(NSMaxX(v), 0, b.size.width - NSMaxX(v), b.size.height));
    if (m.size.width > 0 && m.size.height > 0) PSrectfill(m.origin.x, m.origin.y, m.size.width, m.size.height);
    m = NSIntersectionRect(rect, NSMakeRect(v.origin.x, 0, v.size.width, v.origin.y));
    if (m.size.width > 0 && m.size.height > 0) PSrectfill(m.origin.x, m.origin.y, m.size.width, m.size.height);
}

/* ---------------------------------------------------------- session client */

- (void)sessionDidReceiveData:(NTSession *)s
{
    unsigned int ev = nt_take_events([s term]);

    /* A selection that moved or went away: its cells must draw again. */
    if (ev & (NT_EV_COLORS | NT_EV_SELECTION)) nt_mark_all_dirty([s term]);
    /* The margin takes the default background. */
    if ((ev & NT_EV_COLORS) && [self window]) {
        NSRect v = [view frame];
        if (NSMaxX(v) < [self frame].size.width || v.origin.y > 0)
            [self setNeedsDisplay:YES];
    }
    [view scheduleFrame];
    [owner pane:self events:ev];
}

- (void)sessionDidEnd:(NTSession *)s
{
    [view drawFrameNow];
    [owner paneEnded:self];
}

/* The term view became the first responder (NTTermView.m). */
- (void)termViewBecameFirstResponder
{
    [owner paneBecameActive:self];
}

@end

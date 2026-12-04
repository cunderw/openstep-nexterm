/*
 * NTPane.m: see NTPane.h.
 */
#import "NTPane.h"
#import "NTProfile.h"
#import <AppKit/psops.h>
#include <pwd.h>
#include <string.h>
#include <libc.h>

@implementation NTPane

+ (NSSize)sizeForCols:(int)c rows:(int)r cell:(NSSize)cell
{
    return NSMakeSize(c * cell.width + [NSScroller scrollerWidth], r * cell.height);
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
    *c = (int)((sz.width - [NSScroller scrollerWidth]) / cell.width + 0.01);
    *r = (int)(sz.height / cell.height + 0.01);
    if (*c < 1) *c = 1;
    if (*r < 1) *r = 1;
}

- (id)initWithFrame:(NSRect)f owner:(id)o paneId:(int)n profile:(NSString *)name
{
    NTProfile *prof = [[NTProfileStore sharedStore] profileNamed:name];
    const NTFontRow *row;
    nt_theme th;
    int c, r;

    if (!prof) prof = [[NTProfileStore sharedStore] defaultProfile];
    row = [prof fontRow];
    [super initWithFrame:f];
    owner = o;
    paneId = n;
    profileName = [[prof name] copy];
    cellsFor(f.size, NSMakeSize(row->cw, row->ch), &c, &r);
    session = [[NTSession alloc] initWithCols:c rows:r client:self];
    if (!session) { [self release]; return nil; }
    view = [[NTTermView alloc] initWithSession:session];
    [view setFontFamily:[NSString stringWithCString:row->family] size:row->size
        cell:NSMakeSize(row->cw, row->ch) baseline:row->base];
    /* The theme: Classic (the Default profile) is the core's own start colours. */
    [prof getTheme:&th];
    nt_theme_apply([session term], &th);
    [view setSelection:th.selection selectionText:th.selection_text cursorText:th.cursor_text];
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

- (BOOL)start:(NSString **)why { return [session start:why]; }
- (NTSession *)session { return session; }
- (NTTermView *)view { return view; }
- (NSScroller *)scroller { return scroller; }
- (int)paneId { return paneId; }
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

/* M4.3 writes the body (the plan, "How an open session takes a change"). */
- (void)applyProfileChange:(NSDictionary *)info
{
}
- (BOOL)isOpaque { return YES; }

- (const char *)title { return nt_title([session term]); }

- (const char *)label
{
    static char shell[256];
    const char *t = [self title];
    if (t[0]) return t;
    if (!shell[0]) {
        struct passwd *pw = getpwuid(getuid());
        const char *s = (pw && pw->pw_shell && pw->pw_shell[0]) ? pw->pw_shell : "/bin/sh", *b = strrchr(s, '/');
        strncpy(shell, b ? b + 1 : s, sizeof(shell) - 1);
    }
    return shell;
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
    [view setFrame:NSMakeRect(0, sz.height - r * cell.height, c * cell.width, r * cell.height)];
    [scroller setFrame:NSMakeRect(sz.width - sw, 0, sw, sz.height)];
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

/* The margin right of the cells and below them, in the default background. */
- (void)drawRect:(NSRect)rect
{
    NSRect b = [self bounds], v = [view frame], m;
    float sw = [NSScroller scrollerWidth];
    nt_term *t = [session term];
    unsigned int c = nt_rgb(t, NT_COLOR_DEFAULT, nt_mode(t, NT_MODE_REVERSE));

    PSsetrgbcolor(((c >> 16) & 255) / 255.0, ((c >> 8) & 255) / 255.0, (c & 255) / 255.0);
    m = NSIntersectionRect(rect, NSMakeRect(NSMaxX(v), 0, b.size.width - sw - NSMaxX(v), b.size.height));
    if (m.size.width > 0 && m.size.height > 0) PSrectfill(m.origin.x, m.origin.y, m.size.width, m.size.height);
    m = NSIntersectionRect(rect, NSMakeRect(0, 0, NSMaxX(v), v.origin.y));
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
        if (NSMaxX(v) + [NSScroller scrollerWidth] < [self frame].size.width || v.origin.y > 0)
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

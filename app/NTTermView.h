/*
 * NTTermView: draws the core screen of one session and sends keys to it.
 */
#import <AppKit/AppKit.h>
#import "NTSession.h"

@interface NSObject (NTProbeTarget)
- (void)probeKeyArrived:(NSString *)what;
@end

@interface NTTermView : NSView
{
    NTSession *session;          /* not retained: the pane (NTPane) owns it */
    NSFont *fonts[4];            /* regular, bold, oblique, bold oblique */
    NSString *fontFamily;        /* retained: the family of fonts[0] */
    BOOL fakeBold[4];            /* face i is missing and bold: draw it twice, 1 px apart (Ohlfs 12, 16; not under FAKE_BOLD_MIN_CW) */
    float fontSize;
    float cw, ch, base;          /* the cell and the baseline (from the font table, NTProfile.h) */
    float ul1, ul2;              /* underline and double underline: offsets above the cell bottom */
    unsigned int selRGB, selTextRGB, curTextRGB;   /* the theme's; NT_THEME_NONE: see below */
    float *adv;                  /* cw for each column, for PSxshow */
    int advLen;
    NSTimer *frameTimer;
    double syncStart;
    NSTimer *blinkTimer;
    NSTimer *flashTimer;         /* the visual bell: draws every row again when it fires (M4.3) */
    BOOL blinkOff, focused, altIsMeta;
    BOOL activatingClick;        /* see -takeActivatingClick: ... */
    double activatingTime;       /* ... the timestamp, */
    int activatingWindow;        /* ... the window number */
    NSPoint activatingPoint;     /* ... and the window location of that mouse down */
    id probeTarget;              /* test hook: swallow keys until one arrives */
    /* stats */
    unsigned long frames, fullFrames, copyFrames;
    double drawTotal, drawMax;
    /* M2 */
    int scrollBack;              /* lines above the bottom that the view shows (0: the live screen) */
    unsigned long lastPushed;    /* nt_history_pushed at the last frame */
    NSScroller *scroller;        /* the scroller at the right edge (M2.4) */
    NSPasteboard *pboard;        /* retained; see -pasteboard */
}
/* A view with the Courier 13 cell (8x16, baseline 4). The pane sets the profile's font. */
- (id)initWithSession:(NTSession *)s;
/* The cell of this view (each view has its own since M4.2). */
- (NSSize)cellSize;
- (NSString *)fontFamily;
- (float)fontSize;
- (float)baseline;
/* Load the four faces of family at size (family, family-Bold, family-Oblique,
   family-BoldOblique; a missing face takes the regular face, and a missing bold face then
   draws the regular face twice, 1 px apart), and set the cell and the baseline. Refills the
   PSxshow widths and the underline offsets, marks every row dirty. The view does not resize
   itself: the pane lays out its cells again (M4.3). */
- (void)setFontFamily:(NSString *)family size:(float)size cell:(NSSize)cell baseline:(float)b;
/* The theme colours that the core does not keep (nt.h, nt_theme). NT_THEME_NONE gives
   today's behaviour: a selected cell swaps fg and bg, selected text keeps its colour, and the
   text under a block cursor takes the cell background. */
- (void)setSelection:(unsigned int)sel selectionText:(unsigned int)selText cursorText:(unsigned int)curText;
- (unsigned int)selectionRGB;
- (unsigned int)selectionTextRGB;
- (unsigned int)cursorTextRGB;
- (BOOL)altIsMeta;               /* Alternate as Meta (ESC prefix); the profile's AltIsMeta */
- (void)setAltIsMeta:(BOOL)a;
/* M4.3, after a profile change in the core (NTPane -applyProfileKeys:). */
- (void)cursorDefaultChanged;    /* the cursor default (shape, blink): draw the cursor row now */
- (void)historyChanged;          /* nt_set_history: clamp the view, update the scroller, draw */
/* The visual bell: fill the view with the text colour now, draw every row again 100 ms later.
   Nothing when the view is not on screen. */
- (BOOL)flash;   /* NO when the view is not on screen (nothing shows) */
- (void)scheduleFrame;           /* after new data: draw within 25 ms */
- (void)drawFrameNow;            /* draw the dirty rows at once */
- (void)setFocused:(BOOL)f;
- (void)setProbeTarget:(id)t;    /* t gets -probeKeyArrived: (NSString *) */
/* When this view becomes the first responder while [NSApp currentEvent] is a left mouse down
   inside it (the window makes the clicked view first responder before its mouseDown:), it
   stores that event's timestamp, window number and location. -takeActivatingClick: gives YES
   only for that same event, and clears the stored event in every case (so does
   -resignFirstResponder). The input code (M3.2) asks it in mouseDown: with the event it got,
   so that the first click in an inactive pane only focuses it. A stale YES cannot swallow a
   later real click: a later event has another timestamp.
   The test hook sets it only for a click that goes through the event queue: post the mouse
   down with [NSApp postEvent:atStart:] (M3.2), with a timestamp no other event of the test has.
   A direct -mouseDown: call (the M2.5 mouse verb) does not pass becomeFirstResponder. */
- (BOOL)takeActivatingClick:(NSEvent *)ev;
/* The pane frees the session: stop the timers and forget the session and the anchor.
   (The blink timer keeps the view alive after its window closes.) */
- (void)detach;
- (unsigned long)frames;
- (unsigned long)copyFrames;
- (double)drawTotalMs;
- (double)drawMaxMs;
/* Scrollback view (NTTermView.m, M2.4). */
- (int)scrollBack;               /* the view shows lines -scrollBack .. -scrollBack+rows-1 */
- (void)revealLine:(int)line;    /* scroll so that line (line space, nt.h) is in view */
- (void)setScroller:(id)s;       /* the scroller at the right edge; the view updates it */
- (void)scrollToBottom;          /* show the live screen (scrollBack 0) */
@end

/*
 * NTTermViewInput.m: mouse, selection, Copy and Paste, Services and file drag (M2.5).
 * The category also holds mouseDown:.
 */
@interface NTTermView (Input)
/* Write text to the pty as a paste (the path of Command-V, Services and the paste verb). */
- (void)pasteString:(NSString *)str;
/* Paste file names: shell-quoted, joined with spaces, then a space. */
- (void)insertFilenames:(NSArray *)names;
/* The pasteboard for Copy and Paste: "NeXTermTest" when NEXTERM_TEST is set, else the general one. */
- (NSPasteboard *)pasteboard;
- (void)copy:(id)sender;
- (void)paste:(id)sender;
- (void)selectAll:(id)sender;
/* Drop the one-click anchor when this view holds it (-detach calls it: the anchor pointer
   is not retained, and a new view at the same address would match it). */
- (void)forgetAnchor;
@end

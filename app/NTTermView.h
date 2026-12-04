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
    float cw, ch, base;
    float *adv;                  /* cw for each column, for PSxshow */
    int advLen;
    NSTimer *frameTimer;
    double syncStart;
    NSTimer *blinkTimer;
    BOOL blinkOff, focused, altIsMeta;
    BOOL activatingClick;        /* see -takeActivatingClick */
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
- (id)initWithSession:(NTSession *)s;
+ (NSSize)cellSize;
- (void)scheduleFrame;           /* after new data: draw within 25 ms */
- (void)drawFrameNow;            /* draw the dirty rows at once */
- (void)setFocused:(BOOL)f;
- (void)setProbeTarget:(id)t;    /* t gets -probeKeyArrived: (NSString *) */
/* YES once after this view became the first responder from a left mouse down inside it
   (the window makes the clicked view first responder before its mouseDown:). The input code
   (M3.2) asks it in mouseDown:, so that a first click in an inactive pane only focuses it.
   It clears the flag; so does -resignFirstResponder. */
- (BOOL)takeActivatingClick;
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

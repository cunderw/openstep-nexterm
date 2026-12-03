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
    NTSession *session;          /* not retained: the window controller owns it */
    NSFont *fonts[4];            /* regular, bold, oblique, bold oblique */
    float cw, ch, base;
    float *adv;                  /* cw for each column, for PSxshow */
    int advLen;
    NSTimer *frameTimer;
    double syncStart;
    NSTimer *blinkTimer;
    BOOL blinkOff, focused, altIsMeta;
    id probeTarget;              /* test hook: swallow keys until one arrives */
    /* stats */
    unsigned long frames, fullFrames, copyFrames;
    double drawTotal, drawMax;
}
- (id)initWithSession:(NTSession *)s;
+ (NSSize)cellSize;
- (NSSize)contentSizeForCols:(int)c rows:(int)r;
- (void)scheduleFrame;           /* after new data: draw within 25 ms */
- (void)drawFrameNow;            /* draw the dirty rows at once */
- (void)setFocused:(BOOL)f;
- (void)setProbeTarget:(id)t;    /* t gets -probeKeyArrived: (NSString *) */
/* The window controller frees the session: stop the timers and forget the session.
   (The blink timer keeps the view alive after its window closes.) */
- (void)detach;
- (unsigned long)frames;
- (unsigned long)copyFrames;
- (double)drawTotalMs;
- (double)drawMaxMs;
@end

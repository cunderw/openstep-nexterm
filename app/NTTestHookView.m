/*
 * NTTestHookView.m: test hook verbs for the scrollback view (M2.4).
 *
 *   press NAME [MODS]      a keyDown: event through the window, as a real key arrives
 *                          (the key verb writes nt_key bytes and does not pass the view).
 *                          NAME: a character, space, return, tab, escape, backspace, enter,
 *                          up, down, left, right, home, end, pgup, pgdn, insert, delete.
 *                          MODS: shift, ctrl, alt, cmd, joined in one word (shift+ctrl).
 *   scroller PART          the scroller's action with PART: up, down (one line),
 *                          pageup, pagedown (one page), or a knob FRACTION from 0 (the
 *                          oldest line at the top) to 1 (the live screen)
 *   expect-scroller V P    fail unless the scroller shows value V and knob proportion P
 *                          (to 0.005), and is enabled when P < 1
 *   history N              nt_set_history N
 *   wait-view TOP SECS     wait until the view's top line (-scrollBack) is TOP. For real
 *                          keys and clicks (guitest.sh -keys). A deadline fails the test.
 */
#import "NTTestHook.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

/* A sender for -[NTTermView scrollerAction:] that names the part, as a click would. */
@interface NTFakeScroller : NSObject
{
    NSScrollerPart part;
    float value;
}
- (id)initWithPart:(NSScrollerPart)p value:(float)v;
- (NSScrollerPart)hitPart;
- (float)floatValue;
@end

@implementation NTFakeScroller
- (id)initWithPart:(NSScrollerPart)p value:(float)v
{
    [super init];
    part = p;
    value = v;
    return self;
}
- (NSScrollerPart)hitPart { return part; }
- (float)floatValue { return value; }
@end

static const struct { const char *name; unichar ch; unsigned int flags; } pressNames[] = {
    { "up", NSUpArrowFunctionKey, NSNumericPadKeyMask | NSFunctionKeyMask },
    { "down", NSDownArrowFunctionKey, NSNumericPadKeyMask | NSFunctionKeyMask },
    { "left", NSLeftArrowFunctionKey, NSNumericPadKeyMask | NSFunctionKeyMask },
    { "right", NSRightArrowFunctionKey, NSNumericPadKeyMask | NSFunctionKeyMask },
    { "home", NSHomeFunctionKey, NSFunctionKeyMask }, { "end", NSEndFunctionKey, NSFunctionKeyMask },
    { "pgup", NSPageUpFunctionKey, NSFunctionKeyMask }, { "pgdn", NSPageDownFunctionKey, NSFunctionKeyMask },
    { "insert", NSInsertFunctionKey, NSFunctionKeyMask }, { "delete", NSDeleteFunctionKey, NSFunctionKeyMask },
    { "space", ' ', 0 }, { "return", 0x0D, 0 }, { "tab", 0x09, 0 }, { "escape", 0x1B, 0 },
    { "backspace", 0x7F, 0 }, { "enter", 0x03, NSNumericPadKeyMask }, { 0, 0, 0 } };

static NSTimer *viewTimer;
static int viewTop;
static double viewDeadline, viewStart;

@implementation NTTestHook (View)

- (NSScroller *)viewScroller
{
    NSArray *a = [[[wc window] contentView] subviews];
    int i;
    for (i = 0; i < (int)[a count]; i++)
        if ([[a objectAtIndex:i] isKindOfClass:[NSScroller class]]) return [a objectAtIndex:i];
    return nil;
}

- (void)logView:(const char *)verb
{
    NSScroller *s = [self viewScroller];
    char msg[200];
    sprintf(msg, "%s: top %d history %d; scroller value %.4f proportion %.4f %s", verb,
            -[[wc view] scrollBack], nt_history_count([[wc session] term]),
            [s floatValue], [s knobProportion], [s isEnabled] ? "enabled" : "disabled");
    [self log:msg];
}

- (int)press:(char *)args
{
    char *name = strtok(args, " "), *mods = strtok(0, " ");
    unsigned int flags = 0;
    unichar c = 0, u;
    int i, found = 0;
    NSEvent *ev;

    if (!name) { [self fail:"press needs a name"]; return NT_VERB_STOP; }
    for (i = 0; pressNames[i].name; i++)
        if (strcmp(name, pressNames[i].name) == 0) {
            c = pressNames[i].ch;
            flags = pressNames[i].flags;
            found = 1;
        }
    if (!found && strlen(name) == 1) { c = (unsigned char)name[0]; found = 1; }
    if (!found) { [self fail:"press: unknown key name"]; return NT_VERB_STOP; }
    if (mods) {
        if (strstr(mods, "shift")) flags |= NSShiftKeyMask;
        if (strstr(mods, "ctrl")) flags |= NSControlKeyMask;
        if (strstr(mods, "alt")) flags |= NSAlternateKeyMask;
        if (strstr(mods, "cmd")) flags |= NSCommandKeyMask;
    }
    /* As OPENSTEP sends them (test/KEYS.txt): Control gives the control character, the
       unmodified character stays in charactersIgnoringModifiers. */
    u = c;
    if ((flags & NSControlKeyMask) && c >= '@' && c < 0x7F) u = c & 0x1F;
    ev = [NSEvent keyEventWithType:NSKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0
        windowNumber:[[wc window] windowNumber] context:[NSApp context]
        characters:[NSString stringWithCharacters:&u length:1]
        charactersIgnoringModifiers:[NSString stringWithCharacters:&c length:1]
        isARepeat:NO keyCode:0];
    [[wc window] sendEvent:ev];
    [self logView:"press"];
    return NT_VERB_GO;
}

- (int)scroller:(char *)rest
{
    NSScrollerPart part = NSScrollerKnob;
    float v = 0;
    char *end;
    NTFakeScroller *f;

    while (*rest == ' ') rest++;
    if (strcmp(rest, "up") == 0) part = NSScrollerDecrementLine;
    else if (strcmp(rest, "down") == 0) part = NSScrollerIncrementLine;
    else if (strcmp(rest, "pageup") == 0) part = NSScrollerDecrementPage;
    else if (strcmp(rest, "pagedown") == 0) part = NSScrollerIncrementPage;
    else {
        v = (float)strtod(rest, &end);
        if (end == rest || *end || v < 0 || v > 1) {
            [self fail:"scroller needs up, down, pageup, pagedown or a FRACTION from 0 to 1"];
            return NT_VERB_STOP;
        }
    }
    if (![self viewScroller]) { [self fail:"scroller: the window has no scroller"]; return NT_VERB_STOP; }
    f = [[NTFakeScroller alloc] initWithPart:part value:v];
    [[wc view] performSelector:@selector(scrollerAction:) withObject:f];
    [f release];
    [self logView:"scroller"];
    return NT_VERB_GO;
}

- (int)expectScroller:(char *)rest
{
    NSScroller *s = [self viewScroller];
    float v, p;
    char msg[300];

    [[wc view] drawFrameNow];
    if (sscanf(rest, "%f %f", &v, &p) != 2) { [self fail:"expect-scroller needs VALUE PROPORTION"]; return NT_VERB_STOP; }
    if (!s || fabs([s floatValue] - v) > 0.005 || fabs([s knobProportion] - p) > 0.005 ||
        (p < 0.995) != ([s isEnabled] != NO)) {
        sprintf(msg, "scroller shows value %.4f proportion %.4f %s, not %.4f %.4f",
                s ? [s floatValue] : -1.0, s ? [s knobProportion] : -1.0,
                s && [s isEnabled] ? "enabled" : "disabled", v, p);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    [self logView:"expect-scroller"];
    return NT_VERB_GO;
}

- (void)viewTick:(NSTimer *)tm
{
    char msg[200];

    if (finished || !wc) {
        [viewTimer invalidate];
        [viewTimer release];
        viewTimer = nil;
        return;
    }
    if (-[[wc view] scrollBack] == viewTop || NTNow() > viewDeadline) {
        [viewTimer invalidate];
        [viewTimer release];
        viewTimer = nil;
        if (-[[wc view] scrollBack] != viewTop) {
            sprintf(msg, "wait-view timeout: top is %d, not %d, after %.1f s",
                    -[[wc view] scrollBack], viewTop, NTNow() - viewStart);
            [self fail:msg];
            return;
        }
        sprintf(msg, "wait-view top %d after %.0f ms", viewTop, (NTNow() - viewStart) * 1000.0);
        [self log:msg];
        [self logView:"wait-view"];
        [self step];
    }
}

- (int)waitView:(char *)rest
{
    double secs = 0;

    if (sscanf(rest, "%d %lf", &viewTop, &secs) != 2 || secs <= 0) {
        [self fail:"wait-view needs TOP SECS"];
        return NT_VERB_STOP;
    }
    viewStart = NTNow();
    viewDeadline = viewStart + secs;
    /* The hook's own wait states are in NTTestHook.m: this verb stops the verb loop
       (NT_VERB_STOP without a failure) and its timer runs -step again. */
    viewTimer = [[NSTimer scheduledTimerWithTimeInterval:0.05 target:self
        selector:@selector(viewTick:) userInfo:nil repeats:YES] retain];
    return NT_VERB_STOP;
}

- (int)viewVerb:(const char *)verb rest:(char *)rest
{
    char tmp[256];

    if (strcmp(verb, "press") == 0) {
        strncpy(tmp, rest, 255);
        tmp[255] = 0;
        return [self press:tmp];
    }
    if (strcmp(verb, "scroller") == 0) return [self scroller:rest];
    if (strcmp(verb, "expect-scroller") == 0) return [self expectScroller:rest];
    if (strcmp(verb, "wait-view") == 0) return [self waitView:rest];
    if (strcmp(verb, "history") == 0) {
        int n = atoi(rest);
        if (n < 0 || (n == 0 && rest[0] != '0')) { [self fail:"history needs N >= 0"]; return NT_VERB_STOP; }
        if (nt_set_history([[wc session] term], n) < 0) { [self fail:"history: no memory"]; return NT_VERB_STOP; }
        [[wc view] drawFrameNow];
        [self logView:"history"];
        return NT_VERB_GO;
    }
    return NT_VERB_NOTMINE;
}

@end

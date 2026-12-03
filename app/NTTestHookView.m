/*
 * NTTestHookView.m: test hook verbs for the scrollback view (M2.4):
 * press, scroller, history. None exist yet.
 */
#import "NTTestHook.h"

@implementation NTTestHook (View)

- (int)viewVerb:(const char *)verb rest:(char *)rest
{
    return NT_VERB_NOTMINE;
}

@end

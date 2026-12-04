/*
 * NTTestHookPanes.m: test hook verbs for split panes (M3.2): split v|h, next-pane, prev-pane,
 * close-pane, pane-click ID COL ROW, set-divider ID FRACTION. None exist yet.
 */
#import "NTTestHook.h"

@implementation NTTestHook (Panes)

- (int)panesVerb:(const char *)verb rest:(char *)rest
{
    return NT_VERB_NOTMINE;
}

@end

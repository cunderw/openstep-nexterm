/*
 * NTTestHookTabs.m: test hook verbs for tabs and windows (M3.1): newtab, next-tab, prev-tab,
 * tab-click N [close], newwindow, window N. None exist yet.
 */
#import "NTTestHook.h"

@implementation NTTestHook (Tabs)

- (int)tabsVerb:(const char *)verb rest:(char *)rest
{
    return NT_VERB_NOTMINE;
}

@end

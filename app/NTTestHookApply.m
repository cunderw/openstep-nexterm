/*
 * NTTestHookApply.m: test hook verbs for the live apply of profiles (M4.3):
 * newtab-profile NAME, expect-bells BEEPS FLASHES. Empty in M4.2.
 */
#import "NTTestHook.h"

@implementation NTTestHook (Apply)

- (int)applyVerb:(const char *)verb rest:(char *)rest
{
    return NT_VERB_NOTMINE;
}

@end

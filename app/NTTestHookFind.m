/*
 * NTTestHookFind.m: test hook verbs for the Find panel (M2.6): find, expect-find.
 * None exist yet.
 */
#import "NTTestHook.h"

@implementation NTTestHook (Find)

- (int)findVerb:(const char *)verb rest:(char *)rest
{
    return NT_VERB_NOTMINE;
}

@end

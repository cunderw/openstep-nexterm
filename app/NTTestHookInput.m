/*
 * NTTestHookInput.m: test hook verbs for mouse, pasteboard, Services and file drop (M2.5):
 * mouse, pboard, expect-pboard, wait-pboard, copy, paste-pb, select-all, service-send,
 * service-return, drop. None exist yet.
 */
#import "NTTestHook.h"

@implementation NTTestHook (Input)

- (int)inputVerb:(const char *)verb rest:(char *)rest
{
    return NT_VERB_NOTMINE;
}

- (BOOL)pboardWaitDone
{
    return NO;
}

@end

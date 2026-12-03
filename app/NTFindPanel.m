/*
 * NTFindPanel.m: the Find panel (M2.6 writes the panel and the actions).
 */
#import "NTFindPanel.h"

@implementation NTFindPanel

+ (NTFindPanel *)sharedPanel
{
    static NTFindPanel *shared = nil;
    if (!shared) shared = [[NTFindPanel alloc] init];
    return shared;
}

@end

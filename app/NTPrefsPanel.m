/*
 * NTPrefsPanel.m: see NTPrefsPanel.h.
 */
#import "NTPrefsPanel.h"

@implementation NTPrefsPanel

+ (NTPrefsPanel *)sharedPanel
{
    static NTPrefsPanel *shared;
    if (!shared) shared = [[NTPrefsPanel alloc] init];
    return shared;
}

- (void)dealloc
{
    [panel release];
    [super dealloc];
}

- (void)show
{
    NSBeep();
}

@end

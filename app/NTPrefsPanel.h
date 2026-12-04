/*
 * NTPrefsPanel: the Preferences panel (Info > Preferences..., Command-,). One shared
 * instance. M4.4 builds the panel in code; in M4.2 -show only beeps.
 */
#import <AppKit/AppKit.h>

@interface NTPrefsPanel : NSObject
{
    NSPanel *panel;              /* retained; nil until M4.4 builds it */
}
+ (NTPrefsPanel *)sharedPanel;
/* Order the panel front (M4.2: NSBeep). */
- (void)show;
@end

/*
 * NTFindPanel: the Find panel (M2.6). One shared object for the app.
 * The Find menu items (NTAppDelegate.m) have this object as their target, with the
 * actions orderFrontFindPanel:, findNext:, findPrevious:, enterSelection: and
 * jumpToSelection:. M2.6 writes those methods and builds the panel in code when it
 * is first shown. Until then the menu items have no action to call.
 */
#import <AppKit/AppKit.h>

@interface NTFindPanel : NSObject
{
    NSPanel *panel;              /* made on first use (M2.6) */
}
+ (NTFindPanel *)sharedPanel;
@end

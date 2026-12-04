/*
 * NTTestHookPanel.m: test hook verbs for the Preferences panel (M4.4): prefs-open,
 * prefs-close, prefs-select, prefs-set, prefs-click, dump-prefs, expect-prefs. Empty in M4.2.
 */
#import "NTTestHook.h"

@implementation NTTestHook (Panel)

- (int)panelVerb:(const char *)verb rest:(char *)rest
{
    return NT_VERB_NOTMINE;
}

@end

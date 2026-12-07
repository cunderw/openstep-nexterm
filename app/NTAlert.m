/*
 * NTAlert.m: see NTAlert.h.
 */
#import "NTAlert.h"

@implementation NTAlert

+ (BOOL)confirm:(NSString *)text button:(NSString *)button
{
    /* The title names the command (Close, Quit), as NeXT panels do. The text is the
       format's argument, not the format: it may hold a % sign. */
    return NSRunAlertPanel(button, @"%@", button, @"Cancel", nil, text) == NSAlertDefaultReturn;
}

+ (BOOL)confirmPanes:(int)n question:(NSString *)q button:(NSString *)button
{
    return [self confirm:[NSString stringWithFormat:@"%d %s a program. %@", n,
        n == 1 ? "pane runs" : "panes run", q] button:button];
}

+ (void)alert:(NSString *)text
{
    NSRunAlertPanel(@"NeXTerm", @"%@", @"OK", nil, nil, text);
}

@end

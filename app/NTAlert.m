/*
 * NTAlert.m: see NTAlert.h.
 */
#import "NTAlert.h"

static id observer;

@implementation NTAlert

+ (void)setObserver:(id)o { observer = o; }

+ (BOOL)confirm:(NSString *)text button:(NSString *)button
{
    int a = observer ? [observer confirmAnswerFor:text] : -1;

    if (a >= 0) return a != 0;
    [observer confirmWillShow:text];
    /* The text is the format's argument, not the format: it may hold a % sign. */
    a = NSRunAlertPanel(@"NeXTerm", @"%@", button, @"Cancel", nil, text) == NSAlertDefaultReturn;
    [observer confirmShown:text answer:a];
    return a;
}

+ (BOOL)confirmPanes:(int)n question:(NSString *)q button:(NSString *)button
{
    return [self confirm:[NSString stringWithFormat:@"%d %s a program. %@", n,
        n == 1 ? "pane runs" : "panes run", q] button:button];
}

+ (void)alert:(NSString *)text
{
    if (observer) { [observer alertShown:text]; return; }
    NSRunAlertPanel(@"NeXTerm", @"%@", @"OK", nil, nil, text);
}

@end

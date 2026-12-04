/*
 * NTAlert.m: see NTAlert.h.
 */
#import "NTAlert.h"

static id observer;

@implementation NTAlert

+ (void)setObserver:(id)o { observer = o; }

+ (BOOL)confirm:(NSString *)text button:(NSString *)button
{
    /* The observer gets "TITLE: TEXT", so a test checks the title too. */
    NSString *seen = [NSString stringWithFormat:@"%@: %@", button, text];
    int a = observer ? [observer confirmAnswerFor:seen] : -1;

    if (a >= 0) return a != 0;
    [observer confirmWillShow:seen];
    /* The title names the command (Close, Quit), as NeXT panels do. The text is the
       format's argument, not the format: it may hold a % sign. */
    a = NSRunAlertPanel(button, @"%@", button, @"Cancel", nil, text) == NSAlertDefaultReturn;
    [observer confirmShown:seen answer:a];
    return a;
}

+ (BOOL)confirmPanes:(int)n question:(NSString *)q button:(NSString *)button
{
    return [self confirm:[NSString stringWithFormat:@"%d %s a program. %@", n,
        n == 1 ? "pane runs" : "panes run", q] button:button];
}

+ (void)alert:(NSString *)text
{
    if (observer) { [observer alertShown:[@"NeXTerm: " stringByAppendingString:text]]; return; }
    NSRunAlertPanel(@"NeXTerm", @"%@", @"OK", nil, nil, text);
}

@end

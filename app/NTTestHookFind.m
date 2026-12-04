/*
 * NTTestHookFind.m: test hook verbs for the Find panel (M2.6).
 *
 *   find TEXT [back] [case]   show the panel, put TEXT (C escapes) in the text field,
 *                             set "Ignore Case" (off with case), and click Next, or
 *                             Previous with back (-[NSButton performClick:])
 *   find-menu TITLE           the Edit > Find menu item TITLE (Find Next, Find Previous,
 *                             Enter Selection, Jump to Selection, Find Panel...), sent
 *                             to its target as a menu click sends it
 *   expect-find found|notfound   the result of the last find or find-menu search, and
 *                             the status text ("" or "Not found"). A search that did not
 *                             run since the last find fails both.
 *   expect-find-text TEXT     fail unless the text field holds TEXT (C escapes)
 *
 * The panel finds the terminal through [NSApp mainWindow], as a user's click does;
 * the hook does not hand it the window.
 */
#import "NTTestHook.h"
#import "NTFindPanel.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static NSString *testString(char *s)
{
    int n = NTTestUnescape(s);
    return [[[NSString alloc] initWithData:[NSData dataWithBytes:s length:n]
        encoding:NSUTF8StringEncoding] autorelease];
}

@implementation NTTestHook (Find)

- (void)logFind:(const char *)verb
{
    NTFindPanel *fp = [NTFindPanel sharedPanel];
    nt_term *t = [[wc session] term];
    int x0, l0, x1, l1, r = [fp result];
    char msg[300], sel[80];

    if (nt_sel_get(t, &x0, &l0, &x1, &l1)) sprintf(sel, "sel %d,%d-%d,%d", x0, l0, x1, l1);
    else strcpy(sel, "no sel");
    sprintf(msg, "%s: %s; %s; view top %d; main window %s", verb,
            r == NT_FIND_FOUND ? "found" : r == NT_FIND_NOTFOUND ? "notfound" : "no search",
            sel, -[[wc view] scrollBack], [NSApp mainWindow] == [wc window] ? "the terminal" : "OTHER");
    [self log:msg];
}

- (int)find:(char *)rest
{
    NTFindPanel *fp = [NTFindPanel sharedPanel];
    int back = 0, exact = 0, n;
    NSString *s;
    NSButton *b;

    /* trailing words: back, case */
    for (;;) {
        n = strlen(rest);
        if (n > 5 && strcmp(rest + n - 5, " back") == 0) { back = 1; rest[n - 5] = 0; }
        else if (n > 5 && strcmp(rest + n - 5, " case") == 0) { exact = 1; rest[n - 5] = 0; }
        else break;
    }
    s = testString(rest);
    if (!s || [s length] == 0) { [self fail:"find needs TEXT (UTF-8)"]; return NT_VERB_STOP; }
    [fp orderFrontFindPanel:nil];
    [fp setFindString:s];
    [fp setIgnoreCase:!exact];
    [fp clearResult];
    b = back ? [fp previousButton] : [fp nextButton];
    [b performClick:nil];
    [self logFind:"find"];
    return NT_VERB_GO;
}

- (int)findMenu:(char *)rest
{
    id edit = [[NSApp mainMenu] itemWithTitle:@"Edit"], find = nil, item = nil;
    NSString *title = [NSString stringWithCString:rest];
    char msg[200];

    if (edit && [edit hasSubmenu]) find = [[(NSMenu *)[edit target] itemWithTitle:@"Find"] target];
    if (find && [find isKindOfClass:[NSMenu class]]) item = [find itemWithTitle:title];
    if (!item || ![item action]) {
        sprintf(msg, "find-menu: no Edit > Find > %.100s item with an action", rest);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    [[NTFindPanel sharedPanel] clearResult];
    [NSApp sendAction:[item action] to:[item target] from:item];
    [self logFind:"find-menu"];
    return NT_VERB_GO;
}

- (int)expectFind:(char *)rest
{
    NTFindPanel *fp = [NTFindPanel sharedPanel];
    int want, r = [fp result];
    const char *st = [[fp statusText] cString];
    char msg[300];

    if (strcmp(rest, "found") == 0) want = NT_FIND_FOUND;
    else if (strcmp(rest, "notfound") == 0) want = NT_FIND_NOTFOUND;
    else { [self fail:"expect-find needs found or notfound"]; return NT_VERB_STOP; }
    if (r != want || strcmp(st, want == NT_FIND_FOUND ? "" : "Not found") != 0) {
        sprintf(msg, "the last search gave %s with status \"%.100s\", not %s",
                r == NT_FIND_FOUND ? "found" : r == NT_FIND_NOTFOUND ? "notfound" : "no search", st, rest);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    [self logFind:"expect-find"];
    return NT_VERB_GO;
}

- (int)expectFindText:(char *)rest
{
    NSString *want = testString(rest), *got = [[NTFindPanel sharedPanel] findString];
    char msg[400];

    if (!want || ![got isEqualToString:want]) {
        sprintf(msg, "the find field holds \"%.150s\", not \"%.150s\"", [got lossyCString], rest);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    return NT_VERB_GO;
}

- (int)findVerb:(const char *)verb rest:(char *)rest
{
    char tmp[512];

    strncpy(tmp, rest, sizeof(tmp) - 1);
    tmp[sizeof(tmp) - 1] = 0;
    if (strcmp(verb, "find") == 0) return [self find:tmp];
    if (strcmp(verb, "find-menu") == 0) return [self findMenu:tmp];
    if (strcmp(verb, "expect-find") == 0) return [self expectFind:tmp];
    if (strcmp(verb, "expect-find-text") == 0) return [self expectFindText:tmp];
    return NT_VERB_NOTMINE;
}

@end

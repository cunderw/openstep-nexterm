/*
 * NTTestHookPrefs.m: test hook verbs for profiles and themes (M4.2, NTProfile.h).
 *
 * In test mode the store uses the domain "NeXTermTest". The app delegate removes that domain
 * at launch, before the store loads, unless the first verb of the command file is prefs-keep.
 *
 *   prefs-keep           only as the first verb: the app delegate did not clear the domain
 *                        (here it only logs). On any other line it fails the test.
 *   prefs-reset          remove the domain; the store has the Default profile only
 *   prefs-reload         drop the store and load it from a new NSUserDefaults object (the
 *                        launch path); the theme folder stays
 *   profile-new NAME [FROM]          a copy of FROM (default: the default profile)
 *   profile-set NAME KEY [VALUE]     -setValue:forKey:ofProfile:. VALUE is the rest of the
 *                        line and takes C escapes; "Colors.KEY" sets one override; an empty
 *                        VALUE removes it ("Colors" with no VALUE removes every override).
 *                        A Theme VALUE that names no theme FAILS the test (M5.4), so a typo in
 *                        a theme name cannot pass with the Classic colours.
 *   profile-refuse NAME KEY [VALUE]  the same call; the store must refuse it, else the test
 *                        fails (M5.4: for tests that set a bad value on purpose)
 *   profile-rename OLD NEW, profile-delete NAME, profile-default NAME
 * NAME, FROM, OLD and NEW are a word, or a string in quotes (with \" and \\).
 * A store call that refuses does NOT fail the test (except a profile-set of an unknown Theme):
 * the log gets "VERB: refused: REASON", and a dump shows that nothing changed.
 *
 *   info-panel           the action of Info > Info Panel... (to the first responder, as the menu)
 *   expect-info shown|hidden [TEXT]   the Info panel is (not) on screen; "shown" also logs its
 *                        labels. With TEXT (after "shown"), one label must be TEXT (M5.4: the version).
 *   theme-dir PATH       the user theme folder (relative to NEXTERM_TEST_DIR), then read the
 *                        themes again. In test mode there is no user folder before it.
 *   dump-profiles PATH   'default "NAME"', then for each profile in order 'profile "NAME"' and
 *                        its stored keys, sorted, one per line: '  KEY "VALUE"' (an override:
 *                        '  Colors.KEY "VALUE"')
 *   dump-themes PATH     each theme in list order: 'theme "NAME" builtin|user', then each
 *                        file that did not parse, by file name: 'error "FILE" line N: REASON'
 *   dump-colors PATH [ID]
 *                        pane ID (P1, P2, ...; default: the active pane) of the hook's window:
 *                        'pane P<n> profile "NAME"', 'font FAMILY SIZE cell WxH baseline B',
 *                        fg, bg, cursor (nt_rgb), cursortext, selection, selectiontext (the
 *                        view; "none", or "inverse" for the selection), 'color N #RRGGBB' for
 *                        0-15 and 208, 'cursor SHAPE blink yes|no' (the core),
 *                        'bell MODE' (the window's mode for this pane's bell), 'scrollback N'
 *                        (the core: nt_history_limit), 'altmeta yes|no' (the view). Every value is
 *                        the one the pane uses, not the profile's stored value (M4.3).
 */
#import "NTTestHook.h"
#import "NTPane.h"
#import "NTPaneTree.h"
#import "NTProfile.h"
#import "NTAppDelegate.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

@interface NTTestHook (PrefsPrivate)
- (int)writeData:(NSData *)d to:(const char *)p;
@end

/* The next word, or a string in quotes, of *s into out (at most size-1 bytes). 0 when none. */
static int token(char **s, char *out, int size)
{
    char *p = *s;
    int n = 0;

    while (*p == ' ') p++;
    if (!*p) return 0;
    if (*p == '"') {
        for (p++; *p && *p != '"'; p++) {
            if (*p == '\\' && p[1]) p++;
            if (n < size - 1) out[n++] = *p;
        }
        if (*p == '"') p++;
    } else
        for (; *p && *p != ' '; p++)
            if (n < size - 1) out[n++] = *p;
    out[n] = 0;
    *s = p;
    return 1;
}

static NSString *str(const char *s) { return [NSString stringWithCString:s]; }

static void hex(NSMutableData *d, const char *label, unsigned int rgb)
{
    if (rgb == NT_THEME_NONE) NTLayoutPrintf(d, "%s none\n", label);
    else NTLayoutPrintf(d, "%s #%06X\n", label, rgb);
}

@implementation NTTestHook (Prefs)

- (int)writeTo:(const char *)file data:(NSData *)d
{
    char p[1100], msg[1200];
    [self absPath:file into:p];
    if ([self writeData:d to:p]) {
        sprintf(msg, "cannot write %.600s", p);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    return NT_VERB_GO;
}

/* Log a refusal of the store; the test goes on. */
- (int)refused:(const char *)verb ok:(BOOL)ok
{
    char msg[600];
    if (ok) return NT_VERB_GO;
    sprintf(msg, "%s: refused: %.500s", verb, [[[NTProfileStore sharedStore] lastError] cString]);
    [self log:msg];
    return NT_VERB_GO;
}

- (int)dumpProfiles:(const char *)file
{
    NTProfileStore *st = [NTProfileStore sharedStore];
    NSMutableData *d = [NSMutableData data];
    NSArray *ps = [st profiles];
    int i, j;

    NTLayoutPrintf(d, "default ");
    NTLayoutQuoted(d, [[st defaultProfileName] cString]);
    NTLayoutPrintf(d, "\n");
    for (i = 0; i < (int)[ps count]; i++) {
        NTProfile *p = [ps objectAtIndex:i];
        NSMutableDictionary *flat = [NSMutableDictionary dictionary];
        NSArray *keys = [NSArray arrayWithObjects:@"Font", @"FontSize", @"Theme", @"Scrollback",
            @"CursorShape", @"CursorBlink", @"Bell", @"AltIsMeta", @"Term", @"Command", @"Columns", @"Rows", nil];
        NSDictionary *c = [p colors];
        NSArray *ck = [c allKeys], *sorted;
        for (j = 0; j < (int)[keys count]; j++)
            if ([p stringForKey:[keys objectAtIndex:j]])
                [flat setObject:[p stringForKey:[keys objectAtIndex:j]] forKey:[keys objectAtIndex:j]];
        for (j = 0; j < (int)[ck count]; j++)
            [flat setObject:[c objectForKey:[ck objectAtIndex:j]]
                     forKey:[@"Colors." stringByAppendingString:[ck objectAtIndex:j]]];
        NTLayoutPrintf(d, "profile ");
        NTLayoutQuoted(d, [[p name] cString]);
        NTLayoutPrintf(d, "\n");
        sorted = [[flat allKeys] sortedArrayUsingSelector:@selector(compare:)];
        for (j = 0; j < (int)[sorted count]; j++) {
            NTLayoutPrintf(d, "  %s ", [[sorted objectAtIndex:j] cString]);
            NTLayoutQuoted(d, [[flat objectForKey:[sorted objectAtIndex:j]] cString]);
            NTLayoutPrintf(d, "\n");
        }
    }
    return [self writeTo:file data:d];
}

- (int)dumpThemes:(const char *)file
{
    NTProfileStore *st = [NTProfileStore sharedStore];
    NSMutableData *d = [NSMutableData data];
    NSArray *n = [st themeNames], *e = [st themeErrors];
    int i;

    for (i = 0; i < (int)[n count]; i++) {
        NTLayoutPrintf(d, "theme ");
        NTLayoutQuoted(d, [[n objectAtIndex:i] cString]);
        NTLayoutPrintf(d, " %s\n", [st themeIsUser:[n objectAtIndex:i]] ? "user" : "builtin");
    }
    for (i = 0; i < (int)[e count]; i++) NTLayoutPrintf(d, "error %.900s\n", [[e objectAtIndex:i] cString]);
    return [self writeTo:file data:d];
}

- (int)dumpColors:(char *)rest
{
    char file[1024], idArg[32], msg[200];
    static const char *shapes[] = { "block", "underline", "bar" };
    NSMutableData *d = [NSMutableData data];
    NTPane *p;
    NTTermView *v;
    nt_term *t;
    int i, shape;

    if (!token(&rest, file, sizeof(file))) { [self fail:"dump-colors needs PATH [ID]"]; return NT_VERB_STOP; }
    if (token(&rest, idArg, sizeof(idArg))) {
        int n = atoi(idArg[0] == 'P' ? idArg + 1 : idArg);
        if (!(p = n > 0 ? [wc paneWithId:n] : nil)) {
            sprintf(msg, "dump-colors: no pane %.20s in the hook's window", idArg);
            [self fail:msg];
            return NT_VERB_STOP;
        }
    } else p = [wc activePane];
    if (!p) { [self fail:"dump-colors: no pane"]; return NT_VERB_STOP; }
    v = [p view];
    t = [[p session] term];
    NTLayoutPrintf(d, "pane P%d profile ", [p paneId]);
    NTLayoutQuoted(d, [[p profileName] cString]);
    NTLayoutPrintf(d, "\nfont %s %d cell %dx%d baseline %d\n", [[v fontFamily] cString], (int)[v fontSize],
        (int)[v cellSize].width, (int)[v cellSize].height, (int)[v baseline]);
    hex(d, "fg", nt_rgb(t, NT_COLOR_DEFAULT, 1));
    hex(d, "bg", nt_rgb(t, NT_COLOR_DEFAULT, 0));
    hex(d, "cursor", nt_cursor_rgb(t));
    hex(d, "cursortext", [v cursorTextRGB]);
    if ([v selectionRGB] == NT_THEME_NONE) NTLayoutPrintf(d, "selection inverse\n");
    else hex(d, "selection", [v selectionRGB]);
    hex(d, "selectiontext", [v selectionTextRGB]);
    for (i = 0; i < 16; i++) NTLayoutPrintf(d, "color %d #%06X\n", i, nt_rgb(t, NT_COLOR_INDEX(i), 1));
    NTLayoutPrintf(d, "color 208 #%06X\n", nt_rgb(t, NT_COLOR_INDEX(208), 1));
    shape = nt_cursor_shape(t);
    NTLayoutPrintf(d, "cursor %s blink %s\n", shape >= 0 && shape <= 2 ? shapes[shape] : "?",
        nt_cursor_blink(t) ? "yes" : "no");
    /* The applied values: the bell mode the window uses at a bell, the core's scrollback length. */
    NTLayoutPrintf(d, "bell %s\nscrollback %d\naltmeta %s\n", [[wc bellModeOfPane:p] cString],
        nt_history_limit(t), [v altIsMeta] ? "yes" : "no");
    return [self writeTo:file data:d];
}

- (int)prefsVerb:(const char *)verb rest:(char *)rest
{
    NTProfileStore *st;
    char a[256], b[256], msg[700];
    char *r = rest;

    if (strcmp(verb, "prefs-keep") == 0) {
        /* Only the first verb: the app delegate reads that line before the store loads. */
        int i;
        for (i = 0; i < nlines; i++) {
            char *l = lines[i];
            while (*l == ' ' || *l == '\t') l++;
            if (*l && *l != '#') break;
        }
        if (i + 1 != pc) { [self fail:"prefs-keep must be the first verb"]; return NT_VERB_STOP; }
        [self log:"prefs-keep: the app kept the NeXTermTest domain at launch"];
        return NT_VERB_GO;
    }
    if (strcmp(verb, "info-panel") == 0) {
        if (![NSApp sendAction:@selector(orderFrontInfoPanel:) to:nil from:nil]) {
            [self fail:"info-panel: no responder took orderFrontInfoPanel:"];
            return NT_VERB_STOP;
        }
        return NT_VERB_GO;
    }
    if (strcmp(verb, "expect-info") == 0) {
        NSPanel *p = [[NSApp delegate] infoPanel];
        const char *text = strncmp(rest, "shown ", 6) == 0 ? rest + 6 : 0;
        BOOL want = text || strcmp(rest, "shown") == 0, shown = [p isVisible], found = NO;
        NSArray *sub = [[p contentView] subviews];
        int i;
        if (!want && strcmp(rest, "hidden") != 0) { [self fail:"expect-info needs shown [TEXT] or hidden"]; return NT_VERB_STOP; }
        if (want != shown) {
            [self fail:shown ? "the Info panel is on screen" : "the Info panel is not on screen"];
            return NT_VERB_STOP;
        }
        for (i = 0; shown && i < (int)[sub count]; i++)
            if ([[sub objectAtIndex:i] isKindOfClass:[NSTextField class]]) {
                sprintf(msg, "info label: %.600s", [[[sub objectAtIndex:i] stringValue] cString]);
                [self log:msg];
                if (text && strcmp([[[sub objectAtIndex:i] stringValue] cString], text) == 0) found = YES;
            }
        if (text && !found) {
            sprintf(msg, "expect-info: no Info panel label is \"%.300s\"", text);
            [self fail:msg];
            return NT_VERB_STOP;
        }
        sprintf(msg, "info panel %s, key %s", shown ? "shown" : "hidden", [p isKeyWindow] ? "yes" : "no");
        [self log:msg];
        return NT_VERB_GO;
    }
    if (strcmp(verb, "prefs-reset") == 0) { [[NTProfileStore sharedStore] reset]; return NT_VERB_GO; }
    if (strcmp(verb, "prefs-reload") == 0) { [NTProfileStore reloadSharedStore]; return NT_VERB_GO; }
    if (strcmp(verb, "dump-profiles") == 0) {
        if (!token(&r, a, sizeof(a))) { [self fail:"dump-profiles needs PATH"]; return NT_VERB_STOP; }
        return [self dumpProfiles:a];
    }
    if (strcmp(verb, "dump-themes") == 0) {
        if (!token(&r, a, sizeof(a))) { [self fail:"dump-themes needs PATH"]; return NT_VERB_STOP; }
        return [self dumpThemes:a];
    }
    if (strcmp(verb, "dump-colors") == 0) return [self dumpColors:rest];
    if (strcmp(verb, "theme-dir") == 0) {
        char p[1100];
        if (!token(&r, a, sizeof(a))) { [self fail:"theme-dir needs PATH"]; return NT_VERB_STOP; }
        [self absPath:a into:p];
        [[NTProfileStore sharedStore] setThemeDirectory:str(p)];
        sprintf(msg, "theme-dir %.600s: %d themes, %d files with errors", p,
            (int)[[[NTProfileStore sharedStore] themeNames] count], (int)[[[NTProfileStore sharedStore] themeErrors] count]);
        [self log:msg];
        return NT_VERB_GO;
    }
    st = [NTProfileStore sharedStore];
    if (strcmp(verb, "profile-new") == 0) {
        if (!token(&r, a, sizeof(a))) { [self fail:"profile-new needs NAME [FROM]"]; return NT_VERB_STOP; }
        return [self refused:verb ok:[st newProfileNamed:str(a) from:token(&r, b, sizeof(b)) ? str(b) : nil] != nil];
    }
    if (strcmp(verb, "profile-set") == 0 || strcmp(verb, "profile-refuse") == 0) {
        char *val;
        int n, isTheme;
        if (!token(&r, a, sizeof(a)) || !token(&r, b, sizeof(b))) {
            sprintf(msg, "%s needs NAME KEY [VALUE]", verb);
            [self fail:msg];
            return NT_VERB_STOP;
        }
        if (*r == ' ') r++;
        val = strcpy((char *)malloc(strlen(r) + 1), r);
        n = NTTestUnescape(val);
        val[n] = 0;
        sprintf(msg, "%s %.200s %.100s \"%.300s\"", verb, a, b, val);
        [self log:msg];
        isTheme = strcmp(b, "Theme") == 0 && *val && ![st getTheme:0 named:str(val)];
        n = [st setValue:str(val) forKey:str(b) ofProfile:str(a)];
        free(val);
        if (strcmp(verb, "profile-refuse") == 0) {
            if (n) { sprintf(msg, "profile-refuse: the store accepted %.200s of %.200s", b, a); [self fail:msg]; return NT_VERB_STOP; }
            return [self refused:verb ok:NO];
        }
        if (!n && isTheme) {
            sprintf(msg, "profile-set: %.500s", [[st lastError] cString]);
            [self fail:msg];
            return NT_VERB_STOP;
        }
        return [self refused:verb ok:n];
    }
    if (strcmp(verb, "profile-rename") == 0) {
        if (!token(&r, a, sizeof(a)) || !token(&r, b, sizeof(b))) { [self fail:"profile-rename needs OLD NEW"]; return NT_VERB_STOP; }
        return [self refused:verb ok:[st renameProfile:str(a) to:str(b)]];
    }
    if (strcmp(verb, "profile-delete") == 0) {
        if (!token(&r, a, sizeof(a))) { [self fail:"profile-delete needs NAME"]; return NT_VERB_STOP; }
        return [self refused:verb ok:[st deleteProfile:str(a)]];
    }
    if (strcmp(verb, "profile-default") == 0) {
        if (!token(&r, a, sizeof(a))) { [self fail:"profile-default needs NAME"]; return NT_VERB_STOP; }
        return [self refused:verb ok:[st setDefaultProfile:str(a)]];
    }
    return NT_VERB_NOTMINE;
}

@end

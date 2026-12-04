/*
 * NTTestHookPanel.m: test hook verbs for the Preferences panel (M4.4, NTPrefsPanel.h).
 *
 *   prefs-open           the action of Info > Preferences... (orderFrontPreferences: to the first
 *                        responder, as the menu and Command-, send it)
 *   prefs-close          the panel's close (performClose:, as its close box)
 *   prefs-select NAME    select NAME in the profile pop-up and send its action
 *   prefs-set CONTROL [VALUE]
 *                        set the control's value, then send its action to its target, as a user
 *                        change does. VALUE is the rest of the line, with C escapes; quotes
 *                        around it are removed. Pop-ups take an item title, switches yes or
 *                        no, wells RRGGBB, fields any text. A field under edit stops its editing
 *                        first. Fails for a disabled control and for a title that is not an item.
 *                        CONTROL: name font altmeta theme fg bg cursorcolor selection
 *                        color0-color15 scrollback cursor blink bell command term cols rows
 *   prefs-click BUTTON   performClick: on new, duplicate, delete, default or usetheme. Fails
 *                        for a disabled button.
 *   prefs-activate WELL  activate the well (it then takes the colour panel's colour) and make
 *                        the colour panel key, as a click on the well and then on the colour
 *                        panel does
 *   dump-prefs PATH      'panel shown|hidden', 'selected "NAME"', then one line for each control:
 *                        'CONTROL VALUE enabled|disabled'. VALUE: a pop-up 'TITLE' and then
 *                        'items' with every item, a field its text in quotes, a switch yes|no,
 *                        a well #RRGGBB (and 'active' after enabled|disabled when the well
 *                        takes the colour panel's colour), a push button none. Then 'label "TEXT"' (the default
 *                        profile label) and 'beeps N' (refused values since launch).
 *   expect-prefs shown|hidden          the panel is (not) on screen; logs "prefs shown, key yes|no"
 *   expect-colorpanel shown|hidden     the colour panel is (not) on screen (never made: hidden)
 *   expect-findpanel shown|hidden      the Find panel is (not) on screen (never made: hidden);
 *                                      logs "find panel shown, key yes|no"
 *   wait-prefs shown|hidden SECS
 *   wait-findpanel shown|hidden SECS   wait until the panel is (not) on screen; then log as the
 *                        expect verb does ("prefs shown, key yes"). The deadline FAILS the test.
 *                        For real keys (-keys): the keys file waits for the hook to reach the
 *                        verb's line, then sends the key. As wait-view (NTTestHookView.m), the
 *                        verb stops the verb loop and its timer runs -step again.
 */
#import "NTTestHook.h"
#import "NTPaneTree.h"
#import "NTPrefsPanel.h"
#import "NTFindPanel.h"
#import "NTSession.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Defined in NTTestHook (Prefs), NTTestHookPrefs.m. */
@interface NTTestHook (PanelUsesPrefs)
- (int)writeTo:(const char *)file data:(NSData *)d;
@end

/* wait-prefs and wait-findpanel: one wait at a time. */
static NSTimer *panelTimer;
static int panelFind, panelWant;
static double panelDeadline, panelStart;

static const char *controls[] = { "profile", "name", "new", "duplicate", "delete", "default",
    "font", "altmeta", "theme", "usetheme", "fg", "bg", "cursorcolor", "selection",
    "color0", "color1", "color2", "color3", "color4", "color5", "color6", "color7",
    "color8", "color9", "color10", "color11", "color12", "color13", "color14", "color15",
    "scrollback", "cursor", "blink", "bell", "command", "term", "cols", "rows", 0 };

static BOOL isSwitch(const char *n) { return strcmp(n, "altmeta") == 0 || strcmp(n, "blink") == 0; }

static BOOL isPushButton(const char *n)
{
    return strcmp(n, "new") == 0 || strcmp(n, "duplicate") == 0 || strcmp(n, "delete") == 0 ||
        strcmp(n, "default") == 0 || strcmp(n, "usetheme") == 0;
}

static unsigned int wellRGB(NSColorWell *w)
{
    float r, g, b, a;
    NSColor *c = [[w color] colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
    if (!c) return 0xFFFFFFFFU;
    [c getRed:&r green:&g blue:&b alpha:&a];
    return (unsigned int)(r * 255 + 0.5) << 16 | (unsigned int)(g * 255 + 0.5) << 8 | (unsigned int)(b * 255 + 0.5);
}

/* The word after the verb into out; the rest of the line (with one space removed) in *rest. */
static int word(char **s, char *out, int size)
{
    char *p = *s;
    int n = 0;
    while (*p == ' ') p++;
    if (!*p) return 0;
    for (; *p && *p != ' '; p++)
        if (n < size - 1) out[n++] = *p;
    out[n] = 0;
    if (*p == ' ') p++;
    *s = p;
    return 1;
}

/* The value text of a verb: C escapes decoded, quotes around it removed. malloc'd. */
static char *valueText(const char *s)
{
    char *v = strcpy((char *)malloc(strlen(s) + 1), s);
    int n = NTTestUnescape(v);
    v[n] = 0;
    if (n >= 2 && v[0] == '"' && v[n - 1] == '"') {
        memmove(v, v + 1, n - 2);
        v[n - 2] = 0;
    }
    return v;
}

@implementation NTTestHook (Panel)

- (int)dumpPrefs:(char *)rest
{
    NTPrefsPanel *pp = [NTPrefsPanel sharedPanel];
    NSMutableData *d = [NSMutableData data];
    char file[1024];
    int i, j;

    if (!word(&rest, file, sizeof(file))) { [self fail:"dump-prefs needs PATH"]; return NT_VERB_STOP; }
    if (![pp panel]) { [self fail:"dump-prefs: the panel was never opened"]; return NT_VERB_STOP; }
    NTLayoutPrintf(d, "panel %s\nselected ", [[pp panel] isVisible] ? "shown" : "hidden");
    NTLayoutQuoted(d, [[pp selectedProfileName] cString]);
    NTLayoutPrintf(d, "\n");
    for (i = 0; controls[i]; i++) {
        id c = [pp controlNamed:[NSString stringWithCString:controls[i]]];
        NTLayoutPrintf(d, "%s ", controls[i]);
        if ([c isKindOfClass:[NSPopUpButton class]]) {
            NSArray *t = [c itemTitles];
            NTLayoutQuoted(d, [[c titleOfSelectedItem] cString]);
            NTLayoutPrintf(d, " %s items", [c isEnabled] ? "enabled" : "disabled");
            for (j = 0; j < (int)[t count]; j++) {
                NTLayoutPrintf(d, " ");
                NTLayoutQuoted(d, [[t objectAtIndex:j] cString]);
            }
            NTLayoutPrintf(d, "\n");
            continue;
        }
        if ([c isKindOfClass:[NSColorWell class]]) NTLayoutPrintf(d, "#%06X", wellRGB(c));
        else if ([c isKindOfClass:[NSTextField class]]) NTLayoutQuoted(d, [[c stringValue] cString]);
        else if (isSwitch(controls[i])) NTLayoutPrintf(d, "%s", [c state] ? "yes" : "no");
        else NTLayoutPrintf(d, "none");
        NTLayoutPrintf(d, " %s", [c isEnabled] ? "enabled" : "disabled");
        if ([c isKindOfClass:[NSColorWell class]] && [c isActive]) NTLayoutPrintf(d, " active");
        NTLayoutPrintf(d, "\n");
    }
    NTLayoutPrintf(d, "label ");
    NTLayoutQuoted(d, [[[pp defaultLabel] stringValue] cString]);
    NTLayoutPrintf(d, "\nbeeps %d\n", [pp beeps]);
    return [self writeTo:file data:d];
}

/* prefs-set CONTROL [VALUE] */
- (int)prefsSet:(char *)rest
{
    NTPrefsPanel *pp = [NTPrefsPanel sharedPanel];
    char name[64], msg[800], *v;
    id c;

    if (!word(&rest, name, sizeof(name))) { [self fail:"prefs-set needs CONTROL [VALUE]"]; return NT_VERB_STOP; }
    c = [pp controlNamed:[NSString stringWithCString:name]];
    if (!c || isPushButton(name)) {
        sprintf(msg, "prefs-set: no control %.60s (or the panel was never opened)", name);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    if (![c isEnabled]) {
        sprintf(msg, "prefs-set: %.60s is disabled", name);
        [self fail:msg];
        return NT_VERB_STOP;
    }
    v = valueText(rest);
    sprintf(msg, "prefs-set %.60s \"%.600s\"", name, v);
    [self log:msg];
    if ([c isKindOfClass:[NSPopUpButton class]]) {
        NSString *t = [NSString stringWithCString:v];
        if ([c indexOfItemWithTitle:t] < 0) {
            sprintf(msg, "prefs-set: %.60s has no item \"%.600s\"", name, v);
            free(v);
            [self fail:msg];
            return NT_VERB_STOP;
        }
        [c selectItemWithTitle:t];
    } else if ([c isKindOfClass:[NSColorWell class]]) {
        unsigned int rgb;
        char *end;
        rgb = (unsigned int)strtoul(v, &end, 16);
        if (strlen(v) != 6 || *end) {
            free(v);
            [self fail:"prefs-set: a well takes RRGGBB"];
            return NT_VERB_STOP;
        }
        [c setColor:[NSColor colorWithCalibratedRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0
            blue:(rgb & 255) / 255.0 alpha:1.0]];
    } else if ([c isKindOfClass:[NSTextField class]]) {
        if ([c currentEditor]) [c abortEditing];
        [c setStringValue:[NSString stringWithCString:v]];
    } else {
        if (strcmp(v, "yes") != 0 && strcmp(v, "no") != 0) {
            free(v);
            [self fail:"prefs-set: a switch takes yes or no"];
            return NT_VERB_STOP;
        }
        [c setState:strcmp(v, "yes") == 0];
    }
    free(v);
    [c sendAction:[c action] to:[c target]];
    return NT_VERB_GO;
}

/* The window of expect-prefs (0), expect-findpanel (1) or expect-colorpanel (2); nil when never made. */
static NSWindow *panelWindow(int kind)
{
    if (kind == 0) return [[NTPrefsPanel sharedPanel] panel];
    if (kind == 1) return [[NTFindPanel sharedPanel] panel];
    return [NSColorPanel sharedColorPanelExists] ? [NSColorPanel sharedColorPanel] : nil;
}

static const char *panelWhat[] = { "prefs", "find panel", "colour panel" };

/* Log "WHAT shown|hidden, key yes|no" for a panel; returns YES when it is shown. */
- (BOOL)logPanel:(int)kind
{
    NSWindow *w = panelWindow(kind);
    BOOL shown = w && [w isVisible];
    char msg[100];
    sprintf(msg, "%s %s, key %s", panelWhat[kind], shown ? "shown" : "hidden", w && [w isKeyWindow] ? "yes" : "no");
    [self log:msg];
    return shown;
}

- (void)panelTick:(NSTimer *)tm
{
    NSWindow *w;
    BOOL shown;
    char msg[200];

    if (finished) {
        [panelTimer invalidate];
        [panelTimer release];
        panelTimer = nil;
        return;
    }
    w = panelWindow(panelFind);
    shown = w && [w isVisible];
    if (shown == panelWant || NTNow() > panelDeadline) {
        [panelTimer invalidate];
        [panelTimer release];
        panelTimer = nil;
        if (shown != panelWant) {
            sprintf(msg, "wait-%s timeout: the %s is %son screen after %.1f s", panelFind ? "findpanel" : "prefs",
                panelWhat[panelFind], shown ? "" : "not ", NTNow() - panelStart);
            [self fail:msg];
            return;
        }
        sprintf(msg, "wait-%s %s after %.0f ms", panelFind ? "findpanel" : "prefs", shown ? "shown" : "hidden",
            (NTNow() - panelStart) * 1000.0);
        [self log:msg];
        [self logPanel:panelFind];
        [self step];
    }
}

/* wait-prefs|wait-findpanel shown|hidden SECS */
- (int)waitPanel:(int)find rest:(char *)rest
{
    char what[16];
    double secs = 0;

    if (sscanf(rest, "%15s %lf", what, &secs) != 2 || secs <= 0 ||
        (strcmp(what, "shown") != 0 && strcmp(what, "hidden") != 0)) {
        [self fail:find ? "wait-findpanel needs shown|hidden SECS" : "wait-prefs needs shown|hidden SECS"];
        return NT_VERB_STOP;
    }
    panelFind = find;
    panelWant = strcmp(what, "shown") == 0;
    panelStart = NTNow();
    panelDeadline = panelStart + secs;
    panelTimer = [[NSTimer scheduledTimerWithTimeInterval:0.05 target:self
        selector:@selector(panelTick:) userInfo:nil repeats:YES] retain];
    return NT_VERB_STOP;       /* not a failure: the timer runs -step again */
}

- (int)panelVerb:(const char *)verb rest:(char *)rest
{
    NTPrefsPanel *pp = [NTPrefsPanel sharedPanel];
    char a[256], msg[700];
    char *r = rest;

    if (strcmp(verb, "prefs-open") == 0) {
        if (![NSApp sendAction:@selector(orderFrontPreferences:) to:nil from:nil]) {
            [self fail:"prefs-open: no responder took orderFrontPreferences:"];
            return NT_VERB_STOP;
        }
        return NT_VERB_GO;
    }
    if (strcmp(verb, "prefs-close") == 0) {
        if (![pp panel]) { [self fail:"prefs-close: the panel was never opened"]; return NT_VERB_STOP; }
        [[pp panel] performClose:nil];
        return NT_VERB_GO;
    }
    if (strcmp(verb, "prefs-select") == 0) {
        NSPopUpButton *p = [pp controlNamed:@"profile"];
        char *v = valueText(rest);
        NSString *t = [NSString stringWithCString:v];
        free(v);
        if (!p || [p indexOfItemWithTitle:t] < 0) {
            sprintf(msg, "prefs-select: no profile \"%.600s\" in the pop-up", [t cString]);
            [self fail:msg];
            return NT_VERB_STOP;
        }
        [p selectItemWithTitle:t];
        [p sendAction:[p action] to:[p target]];
        return NT_VERB_GO;
    }
    if (strcmp(verb, "prefs-set") == 0) return [self prefsSet:rest];
    if (strcmp(verb, "prefs-click") == 0) {
        id b;
        if (!word(&r, a, sizeof(a))) { [self fail:"prefs-click needs BUTTON"]; return NT_VERB_STOP; }
        b = [pp controlNamed:[NSString stringWithCString:a]];
        if (!isPushButton(a) || !b) {
            sprintf(msg, "prefs-click: no button %.60s (or the panel was never opened)", a);
            [self fail:msg];
            return NT_VERB_STOP;
        }
        if (![b isEnabled]) {
            sprintf(msg, "prefs-click: %.60s is disabled", a);
            [self fail:msg];
            return NT_VERB_STOP;
        }
        [b performClick:nil];
        return NT_VERB_GO;
    }
    if (strcmp(verb, "prefs-activate") == 0) {
        id w;
        if (!word(&r, a, sizeof(a)) || ![(w = [pp controlNamed:[NSString stringWithCString:a]]) isKindOfClass:[NSColorWell class]]) {
            [self fail:"prefs-activate needs a WELL of the opened panel"];
            return NT_VERB_STOP;
        }
        [w activate:YES];
        [[NSColorPanel sharedColorPanel] makeKeyAndOrderFront:nil];
        return NT_VERB_GO;
    }
    if (strcmp(verb, "dump-prefs") == 0) return [self dumpPrefs:rest];
    if (strcmp(verb, "wait-prefs") == 0) return [self waitPanel:0 rest:rest];
    if (strcmp(verb, "wait-findpanel") == 0) return [self waitPanel:1 rest:rest];
    if (strcmp(verb, "expect-prefs") == 0 || strcmp(verb, "expect-findpanel") == 0 ||
        strcmp(verb, "expect-colorpanel") == 0) {
        int kind = strcmp(verb, "expect-prefs") == 0 ? 0 : strcmp(verb, "expect-findpanel") == 0 ? 1 : 2;
        BOOL want = strcmp(rest, "shown") == 0, shown;
        if (!want && strcmp(rest, "hidden") != 0) {
            sprintf(msg, "%s needs shown or hidden", verb);
            [self fail:msg];
            return NT_VERB_STOP;
        }
        shown = [self logPanel:kind];
        if (want != shown) {
            sprintf(msg, "the %s is %son screen", panelWhat[kind], shown ? "" : "not ");
            [self fail:msg];
            return NT_VERB_STOP;
        }
        return NT_VERB_GO;
    }
    return NT_VERB_NOTMINE;
}

@end

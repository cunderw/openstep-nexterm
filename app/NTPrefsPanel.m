/*
 * NTPrefsPanel.m: see NTPrefsPanel.h.
 */
#import "NTPrefsPanel.h"
#import "NTProfile.h"
#include <string.h>

#define PW 532.0                 /* the content size of the panel */
#define PH 496.0
#define ROW 22.0                 /* the height of a field, a pop-up and a button */
/* One left column (designer, M4.4): labels end at content x 91, controls start at x 95. In a
   box (content view at panel x 15) that is label width 76 and control x 80. */
#define COLX 95.0
#define BOXX 80.0
#define COL2 280.0               /* the second column in a box: Cursor, Alternate is Meta, Size */

/* The theme keys of the wells, in tag order, and their test hook names. */
static NSString *wellKeys[NT_PREFS_WELLS] = { @"Foreground", @"Background", @"Cursor", @"Selection",
    @"Color0", @"Color1", @"Color2", @"Color3", @"Color4", @"Color5", @"Color6", @"Color7",
    @"Color8", @"Color9", @"Color10", @"Color11", @"Color12", @"Color13", @"Color14", @"Color15" };
static const char *wellNames[NT_PREFS_WELLS] = { "fg", "bg", "cursorcolor", "selection",
    "color0", "color1", "color2", "color3", "color4", "color5", "color6", "color7",
    "color8", "color9", "color10", "color11", "color12", "color13", "color14", "color15" };

/* Pop-up titles and their stored values. */
static NSString *cursorTitles[] = { @"Block", @"Underline", @"Bar" };
static NSString *cursorValues[] = { @"block", @"underline", @"bar" };
static NSString *bellTitles[] = { @"Beep", @"Flash", @"None" };
static NSString *bellValues[] = { @"beep", @"flash", @"none" };

static NTProfileStore *store(void) { return [NTProfileStore sharedStore]; }

static unsigned int byte(float x)
{
    int v = (int)(x * 255.0 + 0.5);
    return v < 0 ? 0 : v > 255 ? 255 : (unsigned int)v;
}

/* The RGB of a colour as 0xRRGGBB, NT_THEME_NONE when it has no RGB form. */
static unsigned int colorRGB(NSColor *c)
{
    float r, g, b, a;
    c = [c colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
    if (!c) return NT_THEME_NONE;
    [c getRed:&r green:&g blue:&b alpha:&a];
    return byte(r) << 16 | byte(g) << 8 | byte(b);
}

static NSColor *rgbColor(unsigned int rgb)
{
    return [NSColor colorWithCalibratedRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0
        blue:(rgb & 255) / 255.0 alpha:1.0];
}

/* The colour that well i shows for a theme. An inverse selection shows the text colour. */
static unsigned int wellRGB(const nt_theme *th, int i)
{
    switch (i) {
    case 0: return th->fg;
    case 1: return th->bg;
    case 2: return th->cursor;
    case 3: return th->selection == NT_THEME_NONE ? th->fg : th->selection;
    }
    return th->ansi[i - 4];
}

static NSString *fontTitle(const NTFontRow *r)
{
    return [NSString stringWithFormat:@"%s %d (%dx%d)", r->family, r->size, r->cw, r->ch];
}

/* ---------------------------------------------------------------- control makers */

/* A label: no border, no background, not editable. */
static NSTextField *label(NSView *v, NSRect r, NSString *s, NSTextAlignment align)
{
    NSTextField *t = [[NSTextField alloc] initWithFrame:r];
    [t setStringValue:s];
    [t setEditable:NO];
    [t setSelectable:NO];
    [t setBezeled:NO];
    [t setBordered:NO];
    [t setDrawsBackground:NO];
    [t setAlignment:align];
    [v addSubview:t];
    [t release];               /* the superview keeps it */
    return t;
}

static NSButton *button(NSView *v, NSRect r, NSString *title, id target, SEL action)
{
    NSButton *b = [[NSButton alloc] initWithFrame:r];
    [b setTitle:title];
    [b setTarget:target];
    [b setAction:action];
    [v addSubview:b];
    [b release];
    return b;
}

static NSButton *switchButton(NSView *v, NSRect r, NSString *title, id target, SEL action)
{
    NSButton *b = button(v, r, title, target, action);
    [b setButtonType:NSSwitchButton];
    /* a switch made in code draws its box over the centred title without these (NTFindPanel) */
    [b setImagePosition:NSImageLeft];
    [b setAlignment:NSLeftTextAlignment];
    return b;
}

static NSPopUpButton *popUp(NSView *v, NSRect r, id target, SEL action)
{
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:r pullsDown:NO];
    [p setTarget:target];
    [p setAction:action];
    [v addSubview:p];
    [p release];
    return p;
}

static NSTextField *field(NSView *v, NSRect r, id owner)
{
    NSTextField *f = [[NSTextField alloc] initWithFrame:r];
    [f setTarget:owner];
    [f setAction:@selector(commitField:)];
    [f setDelegate:owner];
    [v addSubview:f];
    [f release];
    return f;
}

/* A titled box at the top offset y of the panel; returns its content view. *ch gets the
   content view's height (rows are placed from its top). */
static NSView *box(NSView *cv, float y, float h, NSString *title, float *ch)
{
    NSBox *b = [[NSBox alloc] initWithFrame:NSMakeRect(8, PH - y - h, PW - 16, h)];
    NSView *in;
    [b setTitle:title];
    [cv addSubview:b];
    [b release];
    in = [b contentView];
    *ch = [in frame].size.height;
    return in;
}

/* ---------------------------------------------------------------- the colour wells */

/* A well that makes the colour panel continuous (each move applies) and puts the panel object
   in its delegate (Command-w with the colour panel key closes it, not a pane), before it
   activates. */
@interface NTColorWell : NSColorWell
@end

@implementation NTColorWell
- (void)activate:(BOOL)exclusive
{
    NSColorPanel *cp = [NSColorPanel sharedColorPanel];
    [cp setContinuous:YES];
    [cp setDelegate:[NTPrefsPanel sharedPanel]];
    [super activate:exclusive];
}
@end

/* ---------------------------------------------------------------- NTPrefsPanel */

@interface NTPrefsPanel (Private)
- (void)build;
- (void)refresh;
- (void)endEditing;
- (void)setCurrent:(NSString *)n;
- (void)beep;
@end

@implementation NTPrefsPanel

+ (NTPrefsPanel *)sharedPanel
{
    static NTPrefsPanel *shared;
    if (!shared) shared = [[NTPrefsPanel alloc] init];
    return shared;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [panel release];
    [current release];
    [super dealloc];
}

- (void)setCurrent:(NSString *)n
{
    n = [n copy];              /* copy first: n may be current itself */
    [current release];
    current = n;
}

- (void)beep
{
    beeps++;
    NSBeep();
}

/* Build the panel once. It stays for the life of the app (the close box only hides it). */
- (void)build
{
    NSView *cv, *in;
    float ch, x;
    int i;

    if (panel) return;
    panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, PW, PH)
        styleMask:NSTitledWindowMask | NSClosableWindowMask backing:NSBackingStoreBuffered defer:YES];
    [panel setTitle:@"Preferences"];
    [panel setReleasedWhenClosed:NO];
    [panel setDelegate:self];
    cv = [panel contentView];

    /* Profile row and Name row. */
    label(cv, NSMakeRect(8, PH - 14 - ROW + 2, COLX - 12, 18), @"Profile:", NSRightTextAlignment);
    profilePop = popUp(cv, NSMakeRect(COLX, PH - 14 - ROW, 128, ROW), self, @selector(selectProfile:));
    newButton = button(cv, NSMakeRect(234, PH - 14 - ROW, 50, ROW), @"New", self, @selector(newProfile:));
    dupButton = button(cv, NSMakeRect(290, PH - 14 - ROW, 74, ROW), @"Duplicate", self, @selector(duplicateProfile:));
    deleteButton = button(cv, NSMakeRect(370, PH - 14 - ROW, 60, ROW), @"Delete", self, @selector(deleteProfile:));
    defaultButton = button(cv, NSMakeRect(436, PH - 14 - ROW, 88, ROW), @"Make Default", self, @selector(makeDefault:));
    label(cv, NSMakeRect(8, PH - 46 - ROW + 2, COLX - 12, 18), @"Name:", NSRightTextAlignment);
    nameField = field(cv, NSMakeRect(COLX, PH - 46 - ROW, 202, ROW), self);
    defaultLabel = label(cv, NSMakeRect(COLX + 212, PH - 46 - ROW + 2, 214, 18), @"", NSLeftTextAlignment);

    /* Text. */
    in = box(cv, 76, 60, @"Text", &ch);
    label(in, NSMakeRect(0, ch - 6 - ROW + 2, BOXX - 4, 18), @"Font:", NSRightTextAlignment);
    fontPop = popUp(in, NSMakeRect(BOXX, ch - 6 - ROW, 170, ROW), self, @selector(setFontRow:));
    for (i = 0; i < NTFontRowCount(); i++) [fontPop addItemWithTitle:fontTitle(NTFontRowAt(i))];
    altSwitch = switchButton(in, NSMakeRect(COL2, ch - 6 - ROW + 1, 170, 20), @"Alternate is Meta", self,
        @selector(setSwitch:));

    /* Colors. */
    in = box(cv, 142, 152, @"Colors", &ch);
    label(in, NSMakeRect(0, ch - 6 - ROW + 2, BOXX - 4, 18), @"Theme:", NSRightTextAlignment);
    themePop = popUp(in, NSMakeRect(BOXX, ch - 6 - ROW, 170, ROW), self, @selector(setTheme:));
    useThemeButton = button(in, NSMakeRect(354, ch - 6 - ROW, 140, ROW), @"Use Theme Colors", self,
        @selector(useThemeColors:));
    {
        /* the well x of Text, Background, Cursor, Selection: the Selection well ends under the
           right edge of Use Theme Colors. The Text label is in the left column (its frame ends
           4 px before the well); the other labels end 6 px before their wells (text about 8 px). */
        static NSString *titles[] = { @"Text", @"Background", @"Cursor", @"Selection" };
        static const float wx[] = { BOXX, 222, 334, 458 }, lw[] = { BOXX - 4, 92, 68, 72 }, gap[] = { 4, 6, 6, 6 };
        for (i = 0; i < 4; i++) {
            x = wx[i];
            label(in, NSMakeRect(x - gap[i] - lw[i], ch - 36 - ROW + 2, lw[i], 18), titles[i], NSRightTextAlignment);
            wells[i] = [[NTColorWell alloc] initWithFrame:NSMakeRect(x, ch - 36 - 24, 36, 24)];
        }
    }
    label(in, NSMakeRect(0, ch - 66 - ROW + 2, 76, 18), @"Normal", NSRightTextAlignment);
    label(in, NSMakeRect(0, ch - 96 - ROW + 2, 76, 18), @"Bright", NSRightTextAlignment);
    for (i = 0; i < 16; i++)
        wells[4 + i] = [[NTColorWell alloc] initWithFrame:
            NSMakeRect(BOXX + (i % 8) * 44, ch - (i < 8 ? 66 : 96) - 24, 36, 24)];
    for (i = 0; i < NT_PREFS_WELLS; i++) {
        [wells[i] setTag:i];
        [wells[i] setTarget:self];
        [wells[i] setAction:@selector(wellChanged:)];
        [in addSubview:wells[i]];
        [wells[i] release];
    }

    /* Terminal. */
    in = box(cv, 300, 90, @"Terminal", &ch);
    label(in, NSMakeRect(0, ch - 6 - ROW + 2, 76, 18), @"Scrollback:", NSRightTextAlignment);
    scrollField = field(in, NSMakeRect(80, ch - 6 - ROW, 70, ROW), self);
    label(in, NSMakeRect(154, ch - 6 - ROW + 2, 40, 18), @"lines", NSLeftTextAlignment);
    label(in, NSMakeRect(222, ch - 6 - ROW + 2, 54, 18), @"Cursor:", NSRightTextAlignment);
    cursorPop = popUp(in, NSMakeRect(280, ch - 6 - ROW, 104, ROW), self, @selector(setChoice:));
    for (i = 0; i < 3; i++) [cursorPop addItemWithTitle:cursorTitles[i]];
    blinkSwitch = switchButton(in, NSMakeRect(398, ch - 6 - ROW + 1, 80, 20), @"Blink", self, @selector(setSwitch:));
    label(in, NSMakeRect(0, ch - 36 - ROW + 2, 76, 18), @"Bell:", NSRightTextAlignment);
    bellPop = popUp(in, NSMakeRect(80, ch - 36 - ROW, 104, ROW), self, @selector(setChoice:));
    for (i = 0; i < 3; i++) [bellPop addItemWithTitle:bellTitles[i]];

    /* New sessions. */
    in = box(cv, 396, 90, @"New sessions", &ch);
    label(in, NSMakeRect(0, ch - 6 - ROW + 2, 76, 18), @"Command:", NSRightTextAlignment);
    commandField = field(in, NSMakeRect(80, ch - 6 - ROW, 240, ROW), self);
    label(in, NSMakeRect(326, ch - 6 - ROW + 2, 170, 18), @"(empty: the login shell)", NSLeftTextAlignment);
    label(in, NSMakeRect(0, ch - 36 - ROW + 2, 76, 18), @"TERM:", NSRightTextAlignment);
    termField = field(in, NSMakeRect(80, ch - 36 - ROW, 130, ROW), self);
    label(in, NSMakeRect(222, ch - 36 - ROW + 2, 54, 18), @"Size:", NSRightTextAlignment);
    colsField = field(in, NSMakeRect(280, ch - 36 - ROW, 44, ROW), self);
    label(in, NSMakeRect(326, ch - 36 - ROW + 2, 14, 18), @"x", NSCenterTextAlignment);
    rowsField = field(in, NSMakeRect(342, ch - 36 - ROW, 44, ROW), self);

    /* Tab goes from field to field. */
    [nameField setNextKeyView:scrollField];
    [scrollField setNextKeyView:commandField];
    [commandField setNextKeyView:termField];
    [termField setNextKeyView:colsField];
    [colsField setNextKeyView:rowsField];
    [rowsField setNextKeyView:nameField];

    [panel center];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(profilesChanged:)
        name:NTProfileDidChangeNotification object:nil];
}

- (void)show
{
    [self build];
    [store() loadThemes];      /* user themes: read at launch and when the panel opens */
    if (!current || ![store() profileNamed:current]) [self setCurrent:[store() defaultProfileName]];
    [self refresh];
    [panel makeKeyAndOrderFront:nil];
}

/* ---------------------------------------------------------------- show the store */

/* Each setter changes a control only when its value differs (no redraw for a same value).
   A field under edit keeps the user's text. */
static void setText(NSTextField *f, NSString *s)
{
    if ([f currentEditor] || [[f stringValue] isEqualToString:s]) return;
    [f setStringValue:s];
}

/* Make the items of a pop-up the titles a, only when they differ; then select t. */
static void setItems(NSPopUpButton *p, NSArray *a, NSString *t)
{
    if (a && ![[p itemTitles] isEqual:a]) {
        [p removeAllItems];
        [p addItemsWithTitles:a];
    }
    if (t && ![[p titleOfSelectedItem] isEqualToString:t]) [p selectItemWithTitle:t];
}

static void setEnabled(NSControl *c, BOOL on)
{
    if ([c isEnabled] != on) [c setEnabled:on];
}

static int indexOf(NSString **values, NSString *v)
{
    int i;
    for (i = 0; i < 3; i++)
        if ([values[i] isEqualToString:v]) return i;
    return 0;
}

- (void)refresh
{
    NTProfileStore *st = store();
    NTProfile *p;
    nt_theme th;
    BOOL isDefault, isDefaultName;
    int i;

    if (!panel) return;
    p = [st profileNamed:current];
    if (!p) {
        [self setCurrent:[st defaultProfileName]];
        p = [st profileNamed:current];
    }
    isDefault = [current isEqualToString:[st defaultProfileName]];
    isDefaultName = [current isEqualToString:@"Default"];

    setItems(profilePop, [st profileNames], current);
    setText(nameField, current);
    setEnabled(nameField, !isDefaultName);
    setText(defaultLabel, isDefault ? @"The default profile" : @"");
    setEnabled(deleteButton, !isDefault && !isDefaultName);
    setEnabled(defaultButton, !isDefault);

    setItems(fontPop, nil, fontTitle([p fontRow]));
    if ([altSwitch state] != [p altIsMeta]) [altSwitch setState:[p altIsMeta]];

    setItems(themePop, [st themeNames], [p themeName]);
    setEnabled(useThemeButton, [[p colors] count] > 0);
    [p getTheme:&th];
    for (i = 0; i < NT_PREFS_WELLS; i++)
        if (colorRGB([wells[i] color]) != wellRGB(&th, i)) [wells[i] setColor:rgbColor(wellRGB(&th, i))];

    setText(scrollField, [NSString stringWithFormat:@"%d", [p scrollback]]);
    setItems(cursorPop, nil, cursorTitles[[p cursorShape] == NT_CURSOR_UNDERLINE ? 1 : [p cursorShape] == NT_CURSOR_BAR ? 2 : 0]);
    if ([blinkSwitch state] != [p cursorBlink]) [blinkSwitch setState:[p cursorBlink]];
    setItems(bellPop, nil, bellTitles[indexOf(bellValues, [p bell])]);

    setText(commandField, [p command]);
    setText(termField, [p term]);
    setText(colsField, [NSString stringWithFormat:@"%d", [p columns]]);
    setText(rowsField, [NSString stringWithFormat:@"%d", [p rows]]);
}

- (void)profilesChanged:(NSNotification *)n
{
    NSDictionary *u = [n userInfo];

    if ([[u objectForKey:@"Change"] isEqualToString:@"rename"] && [[u objectForKey:@"OldName"] isEqualToString:current])
        [self setCurrent:[u objectForKey:@"Name"]];
    if ([panel isVisible]) [self refresh];
}

/* End the editing of a field, so that its value goes to the profile it was typed for. */
- (void)endEditing
{
    if (panel && ![panel makeFirstResponder:panel]) [panel endEditingFor:nil];
}

/* ---------------------------------------------------------------- actions */

- (void)selectProfile:(id)sender
{
    NSString *t = [profilePop titleOfSelectedItem];
    [[t retain] autorelease];
    [self endEditing];         /* the edit goes to the profile it was typed for */
    if ([store() profileNamed:t]) [self setCurrent:t];
    [self refresh];
}

/* base, else "base 2", "base 3" ...: the first name that no profile has (at most 40 characters). */
- (NSString *)freeName:(NSString *)base
{
    NSString *n;
    int i;
    if ([base length] > 34) base = [base substringToIndex:34];
    for (i = 1; ; i++) {
        n = i == 1 ? base : [NSString stringWithFormat:@"%@ %d", base, i];
        if (![store() profileNamed:n]) return n;
    }
}

/* The callers end the editing first: a pending Name edit renames the profile before they
   read its name. */
- (void)makeProfile:(NSString *)n from:(NSString *)from
{
    if (![store() newProfileNamed:n from:from]) { [self beep]; return; }
    [self setCurrent:n];
    [self refresh];
    [nameField selectText:nil];   /* type the name at once */
}

- (void)newProfile:(id)sender
{
    [self endEditing];
    [self makeProfile:[self freeName:@"Untitled"] from:nil];
}

- (void)duplicateProfile:(id)sender
{
    NSString *from;
    [self endEditing];
    from = [[current retain] autorelease];
    [self makeProfile:[self freeName:[from stringByAppendingString:@" copy"]] from:from];
}

- (void)deleteProfile:(id)sender
{
    NSString *n;
    [self endEditing];
    n = [[current retain] autorelease];
    if (![store() deleteProfile:n]) [self beep];
    /* the notification selects the default profile */
}

- (void)makeDefault:(id)sender
{
    if (![store() setDefaultProfile:current]) [self beep];
}

/* Set one key of the selected profile; a refusal beeps. */
- (BOOL)set:(NSString *)key to:(NSString *)v
{
    if ([store() setValue:v forKey:key ofProfile:current]) return YES;
    [self beep];
    [self refresh];
    return NO;
}

- (void)setFontRow:(id)sender
{
    int i = [fontPop indexOfSelectedItem];
    const NTFontRow *r = NTFontRowAt(i);
    if (!r || ![store() setFont:[NSString stringWithCString:r->family] size:r->size ofProfile:current]) {
        [self beep];
        [self refresh];
    }
}

- (void)setSwitch:(id)sender
{
    [self set:sender == altSwitch ? @"AltIsMeta" : @"CursorBlink" to:[sender state] ? @"YES" : @"NO"];
}

- (void)setChoice:(id)sender
{
    int i = [sender indexOfSelectedItem];
    if (i < 0 || i > 2) return;
    [self set:sender == cursorPop ? @"CursorShape" : @"Bell" to:(sender == cursorPop ? cursorValues : bellValues)[i]];
}

- (void)setTheme:(id)sender
{
    [self set:@"Theme" to:[themePop titleOfSelectedItem]];
}

- (void)useThemeColors:(id)sender
{
    [self set:@"Colors" to:@""];
}

/* A well writes one override, and only when its colour differs from the profile's (the colour
   panel also sends the colour that the well already shows). */
- (void)wellChanged:(id)sender
{
    NTProfile *p = [store() profileNamed:current];
    nt_theme th;
    unsigned int rgb = colorRGB([sender color]);
    int i = [sender tag];

    if (!p || i < 0 || i >= NT_PREFS_WELLS || rgb == NT_THEME_NONE) return;
    [p getTheme:&th];
    if (rgb == wellRGB(&th, i)) return;
    [self set:[@"Colors." stringByAppendingString:wellKeys[i]] to:[NSString stringWithFormat:@"#%06X", rgb]];
}

/* The key of a field, and the value that the store holds for it. */
- (NSString *)keyOfField:(id)f
{
    if (f == scrollField) return @"Scrollback";
    if (f == commandField) return @"Command";
    if (f == termField) return @"Term";
    if (f == colsField) return @"Columns";
    if (f == rowsField) return @"Rows";
    return nil;
}

- (NSString *)storedText:(id)f
{
    NTProfile *p = [store() profileNamed:current];
    if (f == nameField) return current;
    if (f == scrollField) return [NSString stringWithFormat:@"%d", [p scrollback]];
    if (f == commandField) return [p command];
    if (f == termField) return [p term];
    if (f == colsField) return [NSString stringWithFormat:@"%d", [p columns]];
    if (f == rowsField) return [NSString stringWithFormat:@"%d", [p rows]];
    return @"";
}

/* Return in a field, and the end of its editing. The second call for one edit finds the
   stored value in the field and does nothing (one beep for a refused value). */
- (void)commitField:(id)sender
{
    NSString *v = [sender stringValue], *old = [self storedText:sender];
    BOOL ok;

    if (!panel || !current || [v isEqualToString:old]) return;
    if (sender == nameField) ok = [store() renameProfile:current to:v];
    else ok = [store() setValue:v forKey:[self keyOfField:sender] ofProfile:current];
    if (ok) return;            /* the notification shows the stored form */
    if ([sender currentEditor]) [sender abortEditing];
    [sender setStringValue:[self storedText:sender]];
    [self beep];
}

- (void)controlTextDidEndEditing:(NSNotification *)n
{
    [self commitField:[n object]];
}

/* ---------------------------------------------------------------- the panels' delegate */

/* Shell > Close (Command-w) with this panel or the colour panel key: close that panel. */
- (void)closeActive:(id)sender
{
    NSWindow *k = [NSApp keyWindow];
    if (k && (k == panel || ([NSColorPanel sharedColorPanelExists] && k == [NSColorPanel sharedColorPanel])))
        [k performClose:sender];
    else
        NSBeep();
}

- (void)windowWillClose:(NSNotification *)n
{
    int i;
    if ([n object] != panel) return;
    [self endEditing];
    /* a hidden panel takes no colours from the colour panel */
    for (i = 0; i < NT_PREFS_WELLS; i++)
        if ([wells[i] isActive]) [wells[i] deactivate];
}

/* ---------------------------------------------------------------- test hook */

- (NSPanel *)panel { return panel; }
- (NSString *)selectedProfileName { return current; }
- (NSTextField *)defaultLabel { return defaultLabel; }
- (int)beeps { return beeps; }

- (id)controlNamed:(NSString *)n
{
    const char *c = [n cString];
    int i;

    if (!panel || !c) return nil;
    for (i = 0; i < NT_PREFS_WELLS; i++)
        if (strcmp(c, wellNames[i]) == 0) return wells[i];
    if (strcmp(c, "profile") == 0) return profilePop;
    if (strcmp(c, "new") == 0) return newButton;
    if (strcmp(c, "duplicate") == 0) return dupButton;
    if (strcmp(c, "delete") == 0) return deleteButton;
    if (strcmp(c, "default") == 0) return defaultButton;
    if (strcmp(c, "name") == 0) return nameField;
    if (strcmp(c, "font") == 0) return fontPop;
    if (strcmp(c, "altmeta") == 0) return altSwitch;
    if (strcmp(c, "theme") == 0) return themePop;
    if (strcmp(c, "usetheme") == 0) return useThemeButton;
    if (strcmp(c, "scrollback") == 0) return scrollField;
    if (strcmp(c, "cursor") == 0) return cursorPop;
    if (strcmp(c, "blink") == 0) return blinkSwitch;
    if (strcmp(c, "bell") == 0) return bellPop;
    if (strcmp(c, "command") == 0) return commandField;
    if (strcmp(c, "term") == 0) return termField;
    if (strcmp(c, "cols") == 0) return colsField;
    if (strcmp(c, "rows") == 0) return rowsField;
    return nil;
}

@end

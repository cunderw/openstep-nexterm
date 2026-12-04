/*
 * NTPrefsPanel: the Preferences panel (Info > Preferences..., Command-,). One shared
 * instance, built in code at the first -show (M4.4). It edits the profiles of the shared
 * NTProfileStore (NTProfile.h). Every change goes to the store at once, and the store saves
 * it. There is no Apply button.
 *
 * Controls (the test hook names in brackets):
 *   Profile [profile]   a pop-up of the profile names; it selects the profile that the panel edits
 *   New [new]           a new profile "Untitled" ("Untitled 2" ...), a copy of the default profile
 *   Duplicate [duplicate]  a copy of the selected profile, "NAME copy" ("NAME copy 2" ...)
 *   Delete [delete]     delete the selected profile. Disabled for "Default" and for the default
 *                       profile.
 *   Make Default [default]  make the selected profile the default. Disabled for the default profile.
 *   Name [name]         rename the selected profile. Disabled for "Default" (the store keeps
 *                       that name).
 *   Text box:           Font [font] (the rows of the font table, "Courier 13 (8x16)"),
 *                       Alternate is Meta [altmeta]
 *   Colors box:         Theme [theme], Use Theme Colors [usetheme] (remove every override;
 *                       disabled when the profile has none), the wells Text [fg],
 *                       Background [bg], Cursor [cursorcolor], Selection [selection] (an
 *                       "inverse" selection shows the text colour), Normal [color0]-[color7],
 *                       Bright [color8]-[color15]. A well shows the theme colour with the
 *                       profile's override. A well change writes one override (Colors.KEY) of
 *                       the profile; it never changes a theme.
 *   Terminal box:       Scrollback [scrollback], Cursor [cursor] (Block, Underline, Bar),
 *                       Blink [blink], Bell [bell] (Beep, Flash, None)
 *   New sessions box:   Command [command], TERM [term], Size [cols] x [rows]
 *
 * A text field sends its value on Return and when its editing ends (Tab, a click in another
 * field, a profile change, the panel close). When the store refuses a value, the field shows
 * the stored value again and the panel beeps.
 *
 * The panel observes NTProfileDidChangeNotification and shows the store again, so a change
 * from another path (a test verb) shows at once. It follows a rename of the selected profile.
 * When the selected profile is gone (delete, reset, reload), it selects the default profile.
 *
 * Command-w (Shell > Close, closeActive:) with this panel or the colour panel key closes that
 * panel, not a terminal pane: this object is the delegate of both panels, and the delegate of
 * the key window gets an action before the main window. Command-W (performClose:) goes to the
 * key panel itself.
 */
#import <AppKit/AppKit.h>

#define NT_PREFS_WELLS 20      /* fg, bg, cursor, selection, color0-15 */

@interface NTPrefsPanel : NSObject
{
    NSPanel *panel;              /* retained; nil until the first -show */
    NSString *current;           /* the selected profile (a copy of its name) */
    NSPopUpButton *profilePop, *fontPop, *themePop, *cursorPop, *bellPop;
    NSTextField *nameField, *defaultLabel, *scrollField, *commandField, *termField, *colsField, *rowsField;
    NSButton *newButton, *dupButton, *deleteButton, *defaultButton, *useThemeButton, *altSwitch, *blinkSwitch;
    NSColorWell *wells[NT_PREFS_WELLS];
    int beeps;                   /* refused values since launch (the test hook reads it) */
}
+ (NTPrefsPanel *)sharedPanel;
/* Build the panel (once), read the user theme folder again, show the store, order it front. */
- (void)show;

/* For the test hook (NTTestHookPanel.m). */
- (NSPanel *)panel;                           /* nil before the first -show */
- (NSString *)selectedProfileName;
- (id)controlNamed:(NSString *)n;             /* a name in brackets above; nil when none */
- (NSTextField *)defaultLabel;
- (int)beeps;
@end

/*
 * NTPrefsPanel: the Preferences panel (Info > Preferences..., Command-,). One shared
 * instance, built in code at the first -show (M4.4). It edits the profiles of the shared
 * NTProfileStore (NTProfile.h). Every change goes to the store at once, and the store saves
 * it. There is no Apply button.
 *
 * Controls:
 *   Profile             a pop-up of the profile names; it selects the profile that the panel edits
 *   New                 a new profile "Untitled" ("Untitled 2" ...), a copy of the default profile
 *   Duplicate           a copy of the selected profile, "NAME copy" ("NAME copy 2" ...)
 *   Delete              delete the selected profile. Disabled for "Default" and for the default
 *                       profile.
 *   Make Default        make the selected profile the default. Disabled for the default profile.
 *   Name                rename the selected profile. Disabled for "Default" (the store keeps
 *                       that name).
 *   Text box:           Font (the rows of the font table, "Courier 13 (8x16)"),
 *                       Alternate is Meta
 *   Colors box:         Theme, Use Theme Colors (remove every override; disabled when the
 *                       profile has none), the wells Text, Background, Cursor, Selection (an
 *                       "inverse" selection shows the text colour), Normal (colours 0-7),
 *                       Bright (colours 8-15). A well shows the theme colour with the
 *                       profile's override. A well change writes one override (Colors.KEY) of
 *                       the profile; it never changes a theme.
 *   Terminal box:       Scrollback, Cursor (Block, Underline, Bar), Blink, Bell (Beep, Flash,
 *                       None)
 *   New sessions box:   Command, TERM, Size (columns x rows)
 *
 * A text field sends its value on Return and when its editing ends (Tab, a click in another
 * field, a profile change, the panel close). When the store refuses a value, the field shows
 * the stored value again and the panel beeps.
 *
 * The panel observes NTProfileDidChangeNotification and shows the store again, so a change
 * from another path shows at once. It follows a rename of the selected profile.
 * When the selected profile is gone (delete), it selects the default profile.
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
}
+ (NTPrefsPanel *)sharedPanel;
/* Build the panel (once), read the user theme folder again, show the store, order it front. */
- (void)show;
@end

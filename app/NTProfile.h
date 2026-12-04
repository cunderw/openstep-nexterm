/*
 * NTProfile: one profile (a name and string values), and NTProfileStore: the profiles, the
 * default profile, the theme list and the font table, saved in the user defaults (M4.2).
 *
 * Storage. The persistent domain "NeXTermProfiles" ("NeXTermTest" when NEXTERM_TEST is set)
 * holds the keys below. It is not the app's own domain "NeXTerm": AppKit keeps that domain in
 * standardUserDefaults and writes its own state there, and a write from a stale copy would
 * replace the whole domain and drop the profiles. The domain holds:
 *   NTPrefsVersion      "1"
 *   NTProfiles          an array of dictionaries, one for each profile, in pop-up order
 *   NTDefaultProfile    the name of the default profile
 * The store reads the whole domain, changes its keys and writes all of it back
 * (setPersistentDomain:forName: replaces a domain), then synchronizes, after each change.
 *
 * Profile keys. Every value is a string. A missing key or a bad value in the domain takes the
 * default. The store writes back only the keys below.
 *   Name         Default         1-40 printable characters, unique
 *   Font         Courier         a family of the font table
 *   FontSize     13              a size of the font table for Font
 *   Theme        Classic         a built-in or user theme name
 *   Colors       (none)          a dictionary of theme keys (Background, Color1, ...): overrides
 *   Scrollback   10000           0-100000
 *   CursorShape  block           block, underline, bar
 *   CursorBlink  NO              YES, NO
 *   Bell         beep            beep, flash, none
 *   AltIsMeta    YES             YES, NO
 *   Term         xterm-256color  1-40 printable characters
 *   Command      (empty)         empty = the login shell; else /bin/sh -c COMMAND
 *   Columns      80              20-300
 *   Rows         24              5-100
 *
 * Font and FontSize are a pair: only (family, size) rows of the font table are valid.
 *   - Set FontSize N: N must be a row for the profile's Font. Else the store refuses it.
 *   - Set Font F: when (F, FontSize) is a row, FontSize keeps its value. Else, when F has
 *     rows, the store sets Font F and FontSize to F's row nearest to the old size (the smaller
 *     one on a tie). Else it refuses. The notification names Font and FontSize in both cases.
 * The Default profile cannot be renamed. Deleting the default profile (when it is not
 * "Default") makes "Default" the default again. A value out of range takes the default.
 *   - A pop-up of (family, size) rows sets both with -setFont:size:ofProfile:.
 * A pair in the domain that is not a row reads as Courier 13.
 *
 * The Default profile always exists and cannot be deleted. A rename keeps the default.
 *
 * Every change saves, then posts NTProfileDidChangeNotification (object: the store) with
 * userInfo:
 *   Change    "set", "new", "rename", "delete", "default", "reset" or "reload"
 *   Name      the profile (for "default": the new default; for "reset"/"reload": "Default")
 *   Keys      for "set": an array of the keys that changed ("Colors" for any override)
 *   OldName   for "rename": the old name
 */
#import <Foundation/Foundation.h>
#import "nt.h"

extern NSString *NTProfileDidChangeNotification;

/* A measured font row (test/FONTS.txt): the cell width is the screen advance. */
typedef struct NTFontRow {
    const char *family;
    int size, cw, ch, base;
} NTFontRow;

int NTFontRowCount(void);
const NTFontRow *NTFontRowAt(int i);
const NTFontRow *NTFontRowFind(const char *family, int size);   /* 0 when not a row */
const NTFontRow *NTFontRowDefault(void);                        /* Courier 13, 8x16, baseline 4 */

@interface NTProfile : NSObject
{
    NSString *name;
    NSMutableDictionary *values;   /* key -> NSString; "Colors" -> NSMutableDictionary */
}
- (NSString *)name;
- (NSString *)stringForKey:(NSString *)key;   /* the stored value, nil when absent */
- (NSDictionary *)colors;                     /* the overrides, nil when none */
/* Effective values: the stored value when it is valid, else the default. */
- (const NTFontRow *)fontRow;
- (NSSize)cellSize;
- (NSString *)themeName;
/* The named theme (Classic when it does not exist), then the Colors overrides. */
- (void)getTheme:(nt_theme *)th;
- (int)scrollback;
- (int)cursorShape;                           /* NT_CURSOR_* */
- (BOOL)cursorBlink;
- (NSString *)bell;                           /* beep, flash or none */
- (BOOL)altIsMeta;
- (NSString *)term;
- (NSString *)command;                        /* "" for the login shell */
- (int)columns;
- (int)rows;
@end

@interface NTProfileStore : NSObject
{
    NSUserDefaults *defaults;      /* retained: a new object at each load */
    NSString *domain;
    NSMutableArray *profiles;      /* NTProfile, in pop-up order; [0] is not always Default */
    NSString *defaultName;
    NSString *themeDir;            /* nil: no user themes */
    NSMutableArray *themes;        /* NSData of nt_theme, in list order */
    NSMutableArray *themeUser;     /* NSNumber: YES for a user theme */
    NSMutableArray *themeErrors;   /* NSString "\"FILE\" line N: REASON", sorted by file */
    NSString *lastError;           /* why the last call refused */
}
+ (NTProfileStore *)sharedStore;   /* loads at the first call */
/* The launch path again: drop the shared store and load from a new NSUserDefaults object. */
+ (void)reloadSharedStore;
/* Remove the persistent domain and synchronize (test mode, before the first load). */
+ (void)clearDomain;
+ (NSString *)domainName;

- (NSArray *)profiles;
- (NSArray *)profileNames;
- (NTProfile *)profileNamed:(NSString *)n;    /* nil when none */
- (NTProfile *)defaultProfile;
- (NSString *)defaultProfileName;

/* Each returns NO (nil) and sets -lastError when it refuses; nothing changes then. */
- (NTProfile *)newProfileNamed:(NSString *)n from:(NSString *)from;   /* from nil: the default */
- (BOOL)renameProfile:(NSString *)old to:(NSString *)n;
- (BOOL)deleteProfile:(NSString *)n;
/* key is a profile key, or "Colors.KEY" for one override (an empty value removes it),
   or "Colors" with an empty value (remove every override). */
- (BOOL)setValue:(NSString *)v forKey:(NSString *)key ofProfile:(NSString *)n;
- (BOOL)setFont:(NSString *)family size:(int)size ofProfile:(NSString *)n;
- (BOOL)setDefaultProfile:(NSString *)n;
/* Remove the domain: the store has the Default profile only. */
- (void)reset;
- (NSString *)lastError;

/* Themes: built-ins, then the user folder (*.plist); a user theme replaces a built-in of
   the same name in place, other user themes follow, sorted by name. */
- (NSArray *)themeNames;
- (BOOL)themeIsUser:(NSString *)n;
- (BOOL)getTheme:(nt_theme *)th named:(NSString *)n;   /* NO when no such theme */
- (NSArray *)themeErrors;
- (NSString *)themeDirectory;
- (void)setThemeDirectory:(NSString *)path;          /* then reads the themes again */
- (void)loadThemes;
@end

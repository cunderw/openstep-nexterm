/*
 * NTProfile.m: see NTProfile.h.
 */
#import "NTProfile.h"
#include <stdlib.h>
#include <string.h>

NSString *NTProfileDidChangeNotification = @"NTProfileDidChangeNotification";

#define PREFS_VERSION @"1"
#define MAX_THEME_FILE 65536

/* ---------------------------------------------------------------- font table */

/* test/FONTS.txt (M4.0 P2): family, size, cell width (the screen advance), cell height,
   baseline. Courier 13 is today's cell. */
static const NTFontRow fontRows[] = {
    { "Courier", 10, 6, 14, 3 },
    { "Courier", 11, 7, 14, 3 },
    { "Courier", 12, 7, 16, 4 },
    { "Courier", 13, 8, 16, 4 },
    { "Courier", 14, 9, 18, 4 },
    { "Courier", 16, 10, 18, 4 },
    { "Courier", 18, 11, 21, 5 },
    { "Ohlfs", 9, 5, 14, 3 },
    { "Ohlfs", 10, 6, 14, 4 },
    { "Ohlfs", 12, 8, 18, 4 },
    { "Ohlfs", 16, 11, 21, 5 },
};
#define NFONTROWS ((int)(sizeof(fontRows) / sizeof(fontRows[0])))
#define DEFAULT_ROW 3

int NTFontRowCount(void) { return NFONTROWS; }
const NTFontRow *NTFontRowAt(int i) { return i >= 0 && i < NFONTROWS ? &fontRows[i] : 0; }
const NTFontRow *NTFontRowDefault(void) { return &fontRows[DEFAULT_ROW]; }

const NTFontRow *NTFontRowFind(const char *family, int size)
{
    int i;
    if (!family) return 0;
    for (i = 0; i < NFONTROWS; i++)
        if (fontRows[i].size == size && strcmp(fontRows[i].family, family) == 0) return &fontRows[i];
    return 0;
}

/* The row of family nearest to size (the smaller on a tie), 0 when the family has no row. */
static const NTFontRow *nearestRow(const char *family, int size)
{
    const NTFontRow *best = 0;
    int i, d, bd = 0;
    for (i = 0; i < NFONTROWS; i++) {
        if (strcmp(fontRows[i].family, family) != 0) continue;
        d = abs(fontRows[i].size - size);
        if (!best || d < bd) { best = &fontRows[i]; bd = d; }
    }
    return best;
}

/* ---------------------------------------------------------------- values */

/* The keys besides Name and Colors, with their defaults. */
static NSString *knownKeys[] = { @"Font", @"FontSize", @"Theme", @"Scrollback", @"CursorShape",
    @"CursorBlink", @"Bell", @"AltIsMeta", @"Term", @"Command", @"Columns", @"Rows", nil };

static BOOL isKnownKey(NSString *k)
{
    int i;
    for (i = 0; knownKeys[i]; i++)
        if ([k isEqualToString:knownKeys[i]]) return YES;
    return NO;
}

/* 1-6 decimal digits only. */
static BOOL number(NSString *s, int *out)
{
    const char *c = [s cString];
    int i, v = 0;
    if (!c || !c[0] || strlen(c) > 6) return NO;
    for (i = 0; c[i]; i++) {
        if (c[i] < '0' || c[i] > '9') return NO;
        v = v * 10 + (c[i] - '0');
    }
    *out = v;
    return YES;
}

/* min..max characters, none below 0x20 and no DEL. */
static BOOL printable(NSString *s, int min, int max)
{
    int i, n = [s length];
    if (n < min || n > max) return NO;
    for (i = 0; i < n; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < 0x20 || c == 0x7F) return NO;
    }
    return YES;
}

static NSString *yesNo(NSString *v)
{
    NSString *l = [v lowercaseString];
    if ([l isEqualToString:@"yes"]) return @"YES";
    if ([l isEqualToString:@"no"]) return @"NO";
    return nil;
}

static NSString *oneOf(NSString *v, NSString *a, NSString *b, NSString *c)
{
    NSString *l = [v lowercaseString];
    if ([l isEqualToString:a] || [l isEqualToString:b] || [l isEqualToString:c]) return l;
    return nil;
}

/* The stored form of a value for key k (not Font, FontSize, Name or Colors), nil when bad.
   Theme takes any name here; the store checks that the theme exists. */
static NSString *checkValue(NSString *k, NSString *v)
{
    int n;
    if (!v) return nil;
    if ([k isEqualToString:@"Theme"]) return printable(v, 1, 63) ? v : nil;
    if ([k isEqualToString:@"Scrollback"]) return number(v, &n) && n <= 100000 ? [NSString stringWithFormat:@"%d", n] : nil;
    if ([k isEqualToString:@"Columns"]) return number(v, &n) && n >= 20 && n <= 300 ? [NSString stringWithFormat:@"%d", n] : nil;
    if ([k isEqualToString:@"Rows"]) return number(v, &n) && n >= 5 && n <= 100 ? [NSString stringWithFormat:@"%d", n] : nil;
    if ([k isEqualToString:@"CursorShape"]) return oneOf(v, @"block", @"underline", @"bar");
    if ([k isEqualToString:@"Bell"]) return oneOf(v, @"beep", @"flash", @"none");
    if ([k isEqualToString:@"CursorBlink"] || [k isEqualToString:@"AltIsMeta"]) return yesNo(v);
    if ([k isEqualToString:@"Term"]) return printable(v, 1, 40) && [v rangeOfString:@" "].length == 0 ? v : nil;
    if ([k isEqualToString:@"Command"]) return printable(v, 0, 1024) ? v : nil;
    return nil;
}

/* The stored form of a Colors override, nil when bad ("Name" is not a colour). */
static NSString *checkColor(NSString *k, NSString *v)
{
    nt_theme th;
    unsigned int rgb;
    if (!k || !v || [k isEqualToString:@"Name"]) return nil;
    nt_theme_default(&th);
    if (nt_theme_set(&th, [k cString], [v cString]) < 0) return nil;
    if ([k isEqualToString:@"Selection"] && [v isEqualToString:@"inverse"]) return v;
    if (nt_parse_color([v cString], &rgb) < 0) return nil;
    return [NSString stringWithFormat:@"#%06X", rgb];
}

/* ---------------------------------------------------------------- NTProfile */

@interface NTProfile (Private)
- (id)initWithName:(NSString *)n values:(NSDictionary *)v;
- (void)setName:(NSString *)n;
- (NSMutableDictionary *)values;
- (NSDictionary *)plist;
@end

@implementation NTProfile

- (id)initWithName:(NSString *)n values:(NSDictionary *)v
{
    NSEnumerator *e;
    NSString *k;

    [super init];
    name = [n copy];
    values = [[NSMutableDictionary alloc] init];
    /* Only the known keys, and only strings (Colors: a dictionary of strings). */
    e = [v keyEnumerator];
    while ((k = [e nextObject])) {
        id o = [v objectForKey:k];
        if ([k isEqualToString:@"Colors"] && [o isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary *c = [NSMutableDictionary dictionary];
            NSEnumerator *ce = [o keyEnumerator];
            NSString *ck;
            while ((ck = [ce nextObject])) {
                id cv = [o objectForKey:ck];   /* a value that is not a string is skipped */
                if ([ck isKindOfClass:[NSString class]] && [cv isKindOfClass:[NSString class]] &&
                    (cv = checkColor(ck, cv)))
                    [c setObject:cv forKey:ck];
            }
            if ([c count]) [values setObject:c forKey:@"Colors"];
        } else if (isKnownKey(k) && [o isKindOfClass:[NSString class]])
            [values setObject:[[o copy] autorelease] forKey:k];
    }
    return self;
}

- (void)dealloc
{
    [name release];
    [values release];
    [super dealloc];
}

- (NSString *)name { return name; }
- (void)setName:(NSString *)n { [name autorelease]; name = [n copy]; }
- (NSMutableDictionary *)values { return values; }
- (NSString *)stringForKey:(NSString *)key { return [values objectForKey:key]; }
- (NSDictionary *)colors { return [values objectForKey:@"Colors"]; }

- (NSDictionary *)plist
{
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary:values];
    [d setObject:name forKey:@"Name"];
    return d;
}

/* The stored value of k when checkValue takes it, else nil. */
- (NSString *)validFor:(NSString *)k
{
    NSString *v = [values objectForKey:k];
    return v ? checkValue(k, v) : nil;
}

- (const NTFontRow *)fontRow
{
    NSString *f = [values objectForKey:@"Font"], *s = [values objectForKey:@"FontSize"];
    int n = 13;
    const NTFontRow *r;
    if (s && !number(s, &n)) return NTFontRowDefault();
    r = NTFontRowFind(f ? [f cString] : "Courier", n);
    return r ? r : NTFontRowDefault();
}

- (NSSize)cellSize
{
    const NTFontRow *r = [self fontRow];
    return NSMakeSize(r->cw, r->ch);
}

- (NSString *)themeName
{
    NSString *t = [values objectForKey:@"Theme"];
    return t && [[NTProfileStore sharedStore] getTheme:0 named:t] ? t : @"Classic";
}

- (void)getTheme:(nt_theme *)th
{
    NSDictionary *c = [self colors];
    NSArray *k;
    int i;

    if (![[NTProfileStore sharedStore] getTheme:th named:[self themeName]]) nt_theme_default(th);
    k = [[c allKeys] sortedArrayUsingSelector:@selector(compare:)];
    for (i = 0; i < (int)[k count]; i++)
        nt_theme_set(th, [[k objectAtIndex:i] cString], [[c objectForKey:[k objectAtIndex:i]] cString]);
}

- (int)scrollback { NSString *v = [self validFor:@"Scrollback"]; return v ? [v intValue] : 10000; }
- (int)columns { NSString *v = [self validFor:@"Columns"]; return v ? [v intValue] : 80; }
- (int)rows { NSString *v = [self validFor:@"Rows"]; return v ? [v intValue] : 24; }
- (BOOL)cursorBlink { return [[self validFor:@"CursorBlink"] isEqualToString:@"YES"]; }
- (BOOL)altIsMeta { NSString *v = [self validFor:@"AltIsMeta"]; return v ? [v isEqualToString:@"YES"] : YES; }
- (NSString *)bell { NSString *v = [self validFor:@"Bell"]; return v ? v : @"beep"; }
- (NSString *)term { NSString *v = [self validFor:@"Term"]; return v ? v : @"xterm-256color"; }
- (NSString *)command { NSString *v = [self validFor:@"Command"]; return v ? v : @""; }

- (int)cursorShape
{
    NSString *v = [self validFor:@"CursorShape"];
    if ([v isEqualToString:@"underline"]) return NT_CURSOR_UNDERLINE;
    if ([v isEqualToString:@"bar"]) return NT_CURSOR_BAR;
    return NT_CURSOR_BLOCK;
}

@end

/* ---------------------------------------------------------------- NTProfileStore */

static NTProfileStore *shared;

@interface NTProfileStore (Private)
- (void)load;
- (void)save;
- (void)post:(NSString *)change name:(NSString *)n keys:(NSArray *)k old:(NSString *)old;
- (void)refuse:(NSString *)why;
- (int)indexOfName:(NSString *)n;
@end

@implementation NTProfileStore

+ (NSString *)domainName
{
    const char *t = getenv("NEXTERM_TEST");
    return t && t[0] ? @"NeXTermTest" : @"NeXTermProfiles";
}

+ (NTProfileStore *)sharedStore
{
    if (!shared) {
        shared = [[NTProfileStore alloc] init];
        [shared load];
        [shared loadThemes];
    }
    return shared;
}

+ (void)reloadSharedStore
{
    NSString *dir = [[[shared themeDirectory] retain] autorelease];
    [shared release];
    shared = nil;
    [self sharedStore];
    if (dir) [shared setThemeDirectory:dir];
    [shared post:@"reload" name:@"Default" keys:nil old:nil];
}

+ (void)clearDomain
{
    NSUserDefaults *d = [[NSUserDefaults alloc] init];
    [d removePersistentDomainForName:[self domainName]];
    [d synchronize];
    [d release];
}

- (id)init
{
    const char *t = getenv("NEXTERM_TEST");
    [super init];
    domain = [[NTProfileStore domainName] retain];
    profiles = [[NSMutableArray alloc] init];
    defaultName = @"Default";
    themes = [[NSMutableArray alloc] init];
    themeUser = [[NSMutableArray alloc] init];
    themeErrors = [[NSMutableArray alloc] init];
    /* Test mode reads no user themes until the theme-dir verb names a folder. */
    if (!(t && t[0]))
        themeDir = [[NSHomeDirectory() stringByAppendingPathComponent:@"Library/NeXTerm/Themes"] copy];
    return self;
}

- (void)dealloc
{
    [defaults release];
    [domain release];
    [profiles release];
    [defaultName release];
    [themeDir release];
    [themes release];
    [themeUser release];
    [themeErrors release];
    [lastError release];
    [super dealloc];
}

- (NSArray *)profiles { return profiles; }
- (NSString *)defaultProfileName { return defaultName; }
- (NSString *)lastError { return lastError ? lastError : @""; }

- (NSArray *)profileNames
{
    NSMutableArray *a = [NSMutableArray array];
    int i;
    for (i = 0; i < (int)[profiles count]; i++) [a addObject:[[profiles objectAtIndex:i] name]];
    return a;
}

- (int)indexOfName:(NSString *)n
{
    int i;
    for (i = 0; n && i < (int)[profiles count]; i++)
        if ([[[profiles objectAtIndex:i] name] isEqualToString:n]) return i;
    return -1;
}

- (NTProfile *)profileNamed:(NSString *)n
{
    int i = [self indexOfName:n];
    return i < 0 ? nil : [profiles objectAtIndex:i];
}

- (NTProfile *)defaultProfile
{
    NTProfile *p = [self profileNamed:defaultName];
    return p ? p : [self profileNamed:@"Default"];
}

- (void)refuse:(NSString *)why
{
    [lastError release];
    lastError = [why copy];
}

/* Read the domain from a new NSUserDefaults object. Bad entries are skipped; Default is
   always there (first, when the domain lacks it). */
- (void)load
{
    NSDictionary *d;
    NSArray *a;
    NSString *dn;
    int i;

    [defaults release];
    defaults = [[NSUserDefaults alloc] init];
    [profiles removeAllObjects];
    d = [defaults persistentDomainForName:domain];
    a = [d isKindOfClass:[NSDictionary class]] ? [d objectForKey:@"NTProfiles"] : nil;
    if ([a isKindOfClass:[NSArray class]]) {
        for (i = 0; i < (int)[a count]; i++) {
            NSDictionary *pd = [a objectAtIndex:i];
            NSString *n;
            NTProfile *p;
            if (![pd isKindOfClass:[NSDictionary class]]) continue;
            n = [pd objectForKey:@"Name"];
            if (![n isKindOfClass:[NSString class]] || !printable(n, 1, 40) || [self indexOfName:n] >= 0) continue;
            p = [[NTProfile alloc] initWithName:n values:pd];
            [profiles addObject:p];
            [p release];
        }
    }
    if ([self indexOfName:@"Default"] < 0) {
        NTProfile *p = [[NTProfile alloc] initWithName:@"Default" values:nil];
        [profiles insertObject:p atIndex:0];
        [p release];
    }
    dn = [d isKindOfClass:[NSDictionary class]] ? [d objectForKey:@"NTDefaultProfile"] : nil;
    [defaultName release];
    defaultName = [([dn isKindOfClass:[NSString class]] && [self indexOfName:dn] >= 0 ? dn : @"Default") copy];
}

- (void)save
{
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    NSMutableArray *a = [NSMutableArray array];
    NSDictionary *old = [defaults persistentDomainForName:domain];
    int i;

    if ([old isKindOfClass:[NSDictionary class]]) [d addEntriesFromDictionary:old];
    for (i = 0; i < (int)[profiles count]; i++) [a addObject:[[profiles objectAtIndex:i] plist]];
    [d setObject:PREFS_VERSION forKey:@"NTPrefsVersion"];
    [d setObject:a forKey:@"NTProfiles"];
    [d setObject:defaultName forKey:@"NTDefaultProfile"];
    [defaults setPersistentDomain:d forName:domain];
    [defaults synchronize];
}

- (void)post:(NSString *)change name:(NSString *)n keys:(NSArray *)k old:(NSString *)old
{
    NSMutableDictionary *u = [NSMutableDictionary dictionary];
    [u setObject:change forKey:@"Change"];
    [u setObject:n forKey:@"Name"];
    if (k) [u setObject:k forKey:@"Keys"];
    if (old) [u setObject:old forKey:@"OldName"];
    [[NSNotificationCenter defaultCenter] postNotificationName:NTProfileDidChangeNotification
        object:self userInfo:u];
}

- (NTProfile *)newProfileNamed:(NSString *)n from:(NSString *)from
{
    NTProfile *src = from ? [self profileNamed:from] : [self defaultProfile], *p;
    NSMutableDictionary *v;

    if (!printable(n, 1, 40)) { [self refuse:@"a name is 1-40 printable characters"]; return nil; }
    if ([self indexOfName:n] >= 0) { [self refuse:@"a profile with that name exists"]; return nil; }
    if (!src) { [self refuse:@"no profile to copy"]; return nil; }
    /* A deep copy: the Colors dictionary too. */
    v = [NSMutableDictionary dictionaryWithDictionary:[src values]];
    if ([src colors]) [v setObject:[NSMutableDictionary dictionaryWithDictionary:[src colors]] forKey:@"Colors"];
    p = [[NTProfile alloc] initWithName:n values:v];
    [profiles addObject:p];
    [p release];
    [self save];
    [self post:@"new" name:n keys:nil old:nil];
    return p;
}

- (BOOL)renameProfile:(NSString *)old to:(NSString *)n
{
    NTProfile *p = [self profileNamed:old];

    if (!p) { [self refuse:@"no such profile"]; return NO; }
    if ([old isEqualToString:@"Default"]) { [self refuse:@"the Default profile keeps its name"]; return NO; }
    if (!printable(n, 1, 40)) { [self refuse:@"a name is 1-40 printable characters"]; return NO; }
    if ([self indexOfName:n] >= 0) { [self refuse:@"a profile with that name exists"]; return NO; }
    [[old retain] autorelease];
    [p setName:n];
    if ([defaultName isEqualToString:old]) { [defaultName autorelease]; defaultName = [n copy]; }
    [self save];
    [self post:@"rename" name:n keys:nil old:old];
    return YES;
}

- (BOOL)deleteProfile:(NSString *)n
{
    int i = [self indexOfName:n];

    if (i < 0) { [self refuse:@"no such profile"]; return NO; }
    if ([n isEqualToString:@"Default"]) { [self refuse:@"the Default profile cannot be deleted"]; return NO; }
    [[n retain] autorelease];
    [profiles removeObjectAtIndex:i];
    if ([defaultName isEqualToString:n]) { [defaultName release]; defaultName = @"Default"; }
    [self save];
    [self post:@"delete" name:n keys:nil old:nil];
    return YES;
}

- (BOOL)setDefaultProfile:(NSString *)n
{
    if ([self indexOfName:n] < 0) { [self refuse:@"no such profile"]; return NO; }
    n = [n copy];   /* copy first: n may be defaultName itself */
    [defaultName release];
    defaultName = n;
    [self save];
    [self post:@"default" name:n keys:nil old:nil];
    return YES;
}

- (BOOL)setFont:(NSString *)family size:(int)size ofProfile:(NSString *)n
{
    NTProfile *p = [self profileNamed:n];

    if (!p) { [self refuse:@"no such profile"]; return NO; }
    if (!NTFontRowFind([family cString], size)) { [self refuse:@"not a row of the font table"]; return NO; }
    [[p values] setObject:[[family copy] autorelease] forKey:@"Font"];
    [[p values] setObject:[NSString stringWithFormat:@"%d", size] forKey:@"FontSize"];
    [self save];
    [self post:@"set" name:n keys:[NSArray arrayWithObjects:@"Font", @"FontSize", nil] old:nil];
    return YES;
}

- (BOOL)setValue:(NSString *)v forKey:(NSString *)key ofProfile:(NSString *)n
{
    NTProfile *p = [self profileNamed:n];
    NSMutableDictionary *vals = [p values];
    NSString *s;
    int size;

    if (!p) { [self refuse:@"no such profile"]; return NO; }
    if (!v) v = @"";
    if ([key isEqualToString:@"Name"]) return [self renameProfile:n to:v];
    if ([key isEqualToString:@"Font"] || [key isEqualToString:@"FontSize"]) {
        const NTFontRow *r = [p fontRow], *nr;
        if ([key isEqualToString:@"FontSize"]) {
            if (!number(v, &size) || !NTFontRowFind(r->family, size)) {
                [self refuse:[NSString stringWithFormat:@"%@ is not a size of the font table for %s", v, r->family]];
                return NO;
            }
            return [self setFont:[NSString stringWithCString:r->family] size:size ofProfile:n];
        }
        if (!(nr = NTFontRowFind([v cString], r->size)) && !(nr = nearestRow([v cString], r->size))) {
            [self refuse:[NSString stringWithFormat:@"%@ is not a family of the font table", v]];
            return NO;
        }
        return [self setFont:v size:nr->size ofProfile:n];
    }
    if ([key isEqualToString:@"Colors"]) {
        if ([v length]) { [self refuse:@"Colors takes only an empty value (remove the overrides)"]; return NO; }
        [vals removeObjectForKey:@"Colors"];
    } else if ([key hasPrefix:@"Colors."]) {
        NSString *ck = [key substringFromIndex:7];
        NSMutableDictionary *c = [NSMutableDictionary dictionaryWithDictionary:[p colors]];
        if (![v length]) [c removeObjectForKey:ck];
        else if (!(s = checkColor(ck, v))) {
            [self refuse:[NSString stringWithFormat:@"bad colour key or value: %@ %@", ck, v]];
            return NO;
        } else [c setObject:s forKey:ck];
        if ([c count]) [vals setObject:c forKey:@"Colors"];
        else [vals removeObjectForKey:@"Colors"];
        key = @"Colors";
    } else {
        if (!isKnownKey(key)) { [self refuse:[NSString stringWithFormat:@"unknown key %@", key]]; return NO; }
        if (!(s = checkValue(key, v))) { [self refuse:[NSString stringWithFormat:@"bad value for %@", key]]; return NO; }
        if ([key isEqualToString:@"Theme"] && ![self getTheme:0 named:s]) {
            [self refuse:[NSString stringWithFormat:@"no theme %@", s]];
            return NO;
        }
        [vals setObject:s forKey:key];
    }
    [self save];
    [self post:@"set" name:n keys:[NSArray arrayWithObject:key] old:nil];
    return YES;
}

- (void)reset
{
    NTProfile *p;
    [defaults removePersistentDomainForName:domain];
    [defaults synchronize];
    [profiles removeAllObjects];
    p = [[NTProfile alloc] initWithName:@"Default" values:nil];
    [profiles addObject:p];
    [p release];
    [defaultName release];
    defaultName = @"Default";
    [self post:@"reset" name:@"Default" keys:nil old:nil];
}

/* ---------------------------------------------------------------- themes */

- (NSArray *)themeNames
{
    NSMutableArray *a = [NSMutableArray array];
    int i;
    for (i = 0; i < (int)[themes count]; i++)
        [a addObject:[NSString stringWithCString:((const nt_theme *)[[themes objectAtIndex:i] bytes])->name]];
    return a;
}

- (int)themeIndex:(NSString *)n
{
    int i;
    const char *c = [n cString];
    for (i = 0; c && i < (int)[themes count]; i++)
        if (strcmp(((const nt_theme *)[[themes objectAtIndex:i] bytes])->name, c) == 0) return i;
    return -1;
}

- (BOOL)themeIsUser:(NSString *)n
{
    int i = [self themeIndex:n];
    return i >= 0 && [[themeUser objectAtIndex:i] boolValue];
}

- (BOOL)getTheme:(nt_theme *)th named:(NSString *)n
{
    int i = [self themeIndex:n];
    if (i < 0) return NO;
    if (th) memcpy(th, [[themes objectAtIndex:i] bytes], sizeof(nt_theme));
    return YES;
}

- (NSArray *)themeErrors { return themeErrors; }
- (NSString *)themeDirectory { return themeDir; }

- (void)setThemeDirectory:(NSString *)path
{
    path = [path copy];   /* copy first: path may be themeDir itself */
    [themeDir release];
    themeDir = path;
    [self loadThemes];
}

- (void)addTheme:(const nt_theme *)th user:(BOOL)user
{
    NSData *d = [NSData dataWithBytes:th length:sizeof(nt_theme)];
    int i = [self themeIndex:[NSString stringWithCString:th->name]];
    if (i >= 0) {
        [themes replaceObjectAtIndex:i withObject:d];
        [themeUser replaceObjectAtIndex:i withObject:[NSNumber numberWithBool:user]];
    } else {
        [themes addObject:d];
        [themeUser addObject:[NSNumber numberWithBool:user]];
    }
}

- (void)loadThemes
{
    NSArray *files;
    NSMutableArray *users = [NSMutableArray array];
    nt_theme th;
    char err[200];
    int i, n, len;

    [themes removeAllObjects];
    [themeUser removeAllObjects];
    [themeErrors removeAllObjects];
    for (i = 0; i < nt_builtin_theme_count(); i++) {
        const char *text = nt_builtin_theme_text(i, &len);
        nt_theme_default(&th);
        if (text && nt_theme_parse(&th, text, len, 0, 0) == 0) [self addTheme:&th user:NO];
    }
    if (!themeDir) return;
    files = [[[NSFileManager defaultManager] directoryContentsAtPath:themeDir]
        sortedArrayUsingSelector:@selector(compare:)];
    for (i = 0; i < (int)[files count]; i++) {
        NSString *f = [files objectAtIndex:i];
        NSData *d;
        if (![[f pathExtension] isEqualToString:@"plist"]) continue;
        d = [NSData dataWithContentsOfFile:[themeDir stringByAppendingPathComponent:f]];
        nt_theme_default(&th);
        /* A file without Name takes its base name; a base name too long for a name is an
           error only when the file has no Name (th.name stays empty until the parse). */
        n = [[f stringByDeletingPathExtension] cStringLength];
        if (n > 0 && n < (int)sizeof(th.name)) strcpy(th.name, [[f stringByDeletingPathExtension] cString]);
        else th.name[0] = 0;
        err[0] = 0;
        if (!d) strcpy(err, "cannot read the file");
        else if ([d length] > MAX_THEME_FILE) strcpy(err, "the file is larger than 64 KB");
        else if (nt_theme_parse(&th, [d bytes], [d length], err, sizeof(err)) < 0) { if (!err[0]) strcpy(err, "parse error"); }
        if (!err[0] && !th.name[0]) strcpy(err, "no Name, and the file name is too long for a name");
        if (err[0]) {
            [themeErrors addObject:[NSString stringWithFormat:@"\"%@\" %s", f, err]];
            continue;
        }
        [users addObject:[NSData dataWithBytes:&th length:sizeof(th)]];
    }
    /* Replacements of built-ins stay in place; the other user themes follow, sorted by name. */
    {
        NSMutableArray *names = [NSMutableArray array];
        NSMutableDictionary *byName = [NSMutableDictionary dictionary];
        NSArray *sorted;
        for (i = 0; i < (int)[users count]; i++) {
            NSString *nm = [NSString stringWithCString:((const nt_theme *)[[users objectAtIndex:i] bytes])->name];
            if (![byName objectForKey:nm]) [names addObject:nm];
            [byName setObject:[users objectAtIndex:i] forKey:nm];   /* the later file wins */
        }
        sorted = [names sortedArrayUsingSelector:@selector(compare:)];
        for (i = 0; i < (int)[sorted count]; i++)
            [self addTheme:(const nt_theme *)[[byName objectForKey:[sorted objectAtIndex:i]] bytes] user:YES];
    }
}

@end

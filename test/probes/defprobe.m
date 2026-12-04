/*
 * defprobe - M4.0 probe P3. Writes, reads and clears the persistent defaults domain
 * NeXTermProbe, to show where NSUserDefaults stores it and which classes come back.
 * Usage: defprobe write|read|clear|writeread
 *   write      sets the domain to a nested dictionary and array, then synchronize
 *   read       prints the domain from a new NSUserDefaults object, with the class of each value
 *   clear      removes the domain, then synchronize
 *   writeread  write, then read in the same process
 *   hold SECS  load the defaults, wait SECS, then write (another process can write between)
 * Run it as the user who owns the defaults (for example "su me -c").
 * Build: cc -O -Wall -o defprobe defprobe.m -framework Foundation
 */
#import <Foundation/Foundation.h>
#include <libc.h>
#include <stdio.h>
#include <string.h>

#define DOMAIN @"NeXTermProbe"
#define VALUE @"{ NTPrefsVersion = \"1\"; NTProfiles = ({ Name = \"A\"; FontSize = \"13\"; " \
              @"Colors = { Background = \"#FFFFFF\"; }; }); }"

static void classes(id v, const char *path, int depth)
{
    printf("  %*s%s: %s", depth * 2, "", path, [NSStringFromClass([v class]) cString]);
    if ([v isKindOfClass:[NSString class]]) printf(" \"%s\"\n", [v cString]);
    else printf("\n");
    if ([v isKindOfClass:[NSDictionary class]]) {
        NSEnumerator *e = [v keyEnumerator];
        id k;
        while ((k = [e nextObject])) classes([v objectForKey:k], [k cString], depth + 1);
    } else if ([v isKindOfClass:[NSArray class]]) {
        int i;
        char b[16];
        for (i = 0; i < (int)[v count]; i++) {
            sprintf(b, "[%d]", i);
            classes([v objectAtIndex:i], b, depth + 1);
        }
    }
}

static void doWrite(void)
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    id v = [VALUE propertyList];

    printf("write: value class %s\n", [NSStringFromClass([v class]) cString]);
    [d setPersistentDomain:v forName:DOMAIN];
    printf("write: synchronize %s\n", [d synchronize] ? "YES" : "NO");
}

static void doRead(void)
{
    NSUserDefaults *d = [[NSUserDefaults alloc] init];
    NSDictionary *v = [d persistentDomainForName:DOMAIN];

    printf("read: user %s home %s\n", [NSUserName() cString], [NSHomeDirectory() cString]);
    if (!v) printf("read: no domain %s\n", [DOMAIN cString]);
    else {
        printf("read: %s\n", [[v description] cString]);
        classes(v, "domain", 0);
        printf("read: profile 0 FontSize via the array: %s\n",
               [[[[v objectForKey:@"NTProfiles"] objectAtIndex:0] objectForKey:@"FontSize"] cString]);
    }
    [d release];
}

static void doClear(void)
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];

    [d removePersistentDomainForName:DOMAIN];
    printf("clear: synchronize %s\n", [d synchronize] ? "YES" : "NO");
}

int main(int argc, char **argv)
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    const char *m = argc > 1 ? argv[1] : "";

    if (strcmp(m, "write") == 0) doWrite();
    else if (strcmp(m, "read") == 0) doRead();
    else if (strcmp(m, "clear") == 0) doClear();
    else if (strcmp(m, "writeread") == 0) { doWrite(); doRead(); }
    else if (strcmp(m, "hold") == 0 && argc > 2) {
        /* Load the defaults, wait, then write: does a write keep a domain that another
           process wrote in the meantime? */
        printf("hold: %d domains loaded\n", (int)[[[NSUserDefaults standardUserDefaults] searchList] count]);
        fflush(stdout);
        sleep(atoi(argv[2]));
        doWrite();
        printf("hold: after the write this process sees NeXTermProbe2: %s\n",
               [[NSUserDefaults standardUserDefaults] persistentDomainForName:@"NeXTermProbe2"] ? "YES" : "NO");
    }
    else { fprintf(stderr, "usage: defprobe write|read|clear|writeread|hold SECS\n"); return 64; }
    printf("END\n");
    [pool release];
    return 0;
}

/*
 * NTUTF8: UTF-8 and NSString by hand, for the term view (paste, drop, Copy) and the
 * Find panel. The OPENSTEP 4.2 codec decodes a 4-byte sequence into a surrogate pair,
 * but its UTF-8 encoder raises on a surrogate ("didn't convert all characters"), so a
 * copied emoji could not be pasted. Here a pair becomes 4 bytes, and a lone surrogate
 * or a bad byte becomes U+FFFD.
 */
#import <Foundation/Foundation.h>

/* The n bytes of UTF-8 at s as an autoreleased string. */
NSString *NTUTF8String(const char *s, int n);
/* str as UTF-8 in a malloc'd buffer (free it); *len gets the byte count. */
char *NTUTF8Bytes(NSString *str, int *len);

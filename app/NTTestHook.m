/*
 * NTTestHook.m: see NTTestHook.h for the verbs and files.
 */
#import "NTTestHook.h"
#import "NTAppDelegate.h"
#import "NTPane.h"
#import "NTPaneTree.h"
#import "NTAlert.h"
#import "NTFindPanel.h"
#import <AppKit/dpsclient.h>
#include <mach/mach.h>
#include <libc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <ctype.h>
#include <signal.h>
#include <sys/wait.h>
#include <fcntl.h>

#define PROBE_SECS 120.0
#define TICK 0.02

int NTTestUnescape(char *s)
{
    char *o = s, *p = s;
    while (*p) {
        if (*p != '\\' || !p[1]) { *o++ = *p++; continue; }
        p++;
        switch (*p) {
        case 'r': *o++ = '\r'; p++; break;
        case 'n': *o++ = '\n'; p++; break;
        case 't': *o++ = '\t'; p++; break;
        case 'e': *o++ = 27; p++; break;
        case 'a': *o++ = 7; p++; break;
        case 'b': *o++ = 8; p++; break;
        case 'x': {
            int v = 0, i;
            p++;
            for (i = 0; i < 2 && isxdigit(*p); i++, p++)
                v = v * 16 + (isdigit(*p) ? *p - '0' : (tolower(*p) - 'a' + 10));
            *o++ = (char)v;
            break;
        }
        default:
            if (*p >= '0' && *p <= '7') {
                int v = 0, i;
                for (i = 0; i < 3 && *p >= '0' && *p <= '7'; i++, p++) v = v * 8 + (*p - '0');
                *o++ = (char)v;
            } else *o++ = *p++;
        }
    }
    *o = 0;
    return o - s;
}

static const struct { const char *name; int key; } keyNames[] = {
    { "up", NT_KEY_UP }, { "down", NT_KEY_DOWN }, { "right", NT_KEY_RIGHT }, { "left", NT_KEY_LEFT },
    { "home", NT_KEY_HOME }, { "end", NT_KEY_END }, { "pgup", NT_KEY_PGUP }, { "pgdn", NT_KEY_PGDN },
    { "insert", NT_KEY_INSERT }, { "delete", NT_KEY_DELETE }, { "backspace", NT_KEY_BACKSPACE },
    { "tab", NT_KEY_TAB }, { "backtab", NT_KEY_BACKTAB }, { "return", NT_KEY_RETURN },
    { "enter", NT_KEY_KP_ENTER }, { "escape", NT_KEY_ESCAPE }, { 0, 0 } };

@implementation NTTestHook

- (id)initWithFile:(const char *)file controller:(NTWindowController *)c
{
    FILE *f;
    char buf[4096], *e;
    const char *d = getenv("NEXTERM_TEST_DIR");
    int cap = 64;

    [super init];
    wc = [c retain];
    confirmNext = -1;
    [NTAlert setObserver:self];   /* alerts never modal; confirm-next answers */
    strncpy(path, file, sizeof(path) - 1);
    if (d && d[0]) strncpy(dir, d, sizeof(dir) - 1);
    else {
        strncpy(dir, file, sizeof(dir) - 1);
        e = strrchr(dir, '/');
        if (e) *e = 0; else strcpy(dir, ".");
    }
    lines = (char **)malloc(sizeof(char *) * cap);
    f = fopen(path, "r");
    if (f) {
        while (fgets(buf, sizeof(buf), f)) {
            e = buf + strlen(buf);
            while (e > buf && (e[-1] == '\n' || e[-1] == '\r')) *--e = 0;
            if (nlines == cap) { cap *= 2; lines = (char **)realloc(lines, sizeof(char *) * cap); }
            lines[nlines++] = strcpy((char *)malloc(strlen(buf) + 1), buf);
        }
        fclose(f);
    } else nlines = -1;
    t0 = NTNow();
    return self;
}

- (void)fileNamed:(const char *)name text:(const char *)text
{
    char p[1100], tmp[1100];
    FILE *f;
    sprintf(p, "%s/%s", dir, name);
    sprintf(tmp, "%s.tmp", p);
    f = fopen(tmp, "w");
    if (!f) return;
    fputs(text, f);
    fclose(f);
    chmod(tmp, 0666);
    rename(tmp, p);
}

- (void)log:(const char *)what
{
    char p[1100];
    FILE *f;
    sprintf(p, "%s/hook.log", dir);
    f = fopen(p, "a");
    if (!f) return;
    fprintf(f, "%8.3f %s\n", NTNow() - t0, what);
    fclose(f);
    chmod(p, 0666);
}

- (char *)dumpText
{
    nt_term *t = [[wc session] term];
    int n;
    char *buf;
    if (!t) return strcpy((char *)malloc(32), "(the window is closed)\n");
    n = nt_dump(t, 0, 0) + 1;
    buf = (char *)malloc(n);
    nt_dump(t, buf, n);
    return buf;
}

- (int)writeDump:(const char *)p
{
    char *buf = [self dumpText];
    FILE *f = fopen(p, "w");
    if (!f) { free(buf); return -1; }
    fputs(buf, f);
    fclose(f);
    chmod(p, 0666);
    free(buf);
    return 0;
}

- (int)writeViewDump:(const char *)p
{
    nt_term *t = [[wc session] term];
    int n;
    char *buf;
    FILE *f;

    if (!t) {
        buf = strcpy((char *)malloc(32), "(the window is closed)\n");
    } else {
        n = nt_dump_view(t, -[[wc view] scrollBack], 0, 0) + 1;
        buf = (char *)malloc(n);
        nt_dump_view(t, -[[wc view] scrollBack], buf, n);
    }
    f = fopen(p, "w");
    if (!f) { free(buf); return -1; }
    fputs(buf, f);
    fclose(f);
    chmod(p, 0666);
    free(buf);
    return 0;
}

- (void)absPath:(const char *)p into:(char *)res
{
    if (p[0] == '/') strcpy(res, p);
    else sprintf(res, "%s/%s", dir, p);
}

- (void)stopLater
{
    terminating = 1;
    [timer invalidate];
    [timer release];
    timer = nil;
    [NSApp performSelector:@selector(terminate:) withObject:nil afterDelay:0.3];
}

- (void)fail:(const char *)reason
{
    char msg[1500], p[1100];
    if (finished) return;
    finished = 1;
    sprintf(msg, "FAIL line %d: %.600s: %.700s\n", pc, pc > 0 && pc <= nlines ? lines[pc - 1] : "", reason);
    [self log:msg];
    sprintf(p, "%s/hook.fail.dump", dir);
    [self writeDump:p];
    [self fileNamed:"hook.result" text:msg];
    fprintf(stderr, "nexterm test: %s", msg);
    [self stopLater];
}

- (void)pass:(BOOL)quit
{
    if (finished) return;
    finished = 1;
    [self log:quit ? "PASS (quit)" : "PASS (running until hook.quit)"];
    [self fileNamed:"hook.result" text:"PASS\n"];
    if (quit) [self stopLater];
}

- (BOOL)screenHas:(const char *)text
{
    nt_term *t = [[wc session] term];
    char row[4 * 1024 + 8];
    int y, x, n;
    for (y = 0; y < nt_rows(t); y++) {
        const nt_cell *r = nt_row(t, y);
        for (n = 0, x = 0; x < nt_cols(t) && n < (int)sizeof(row) - 5; x++) {
            if (r[x].width == 0) continue;
            if (r[x].ch == 0) row[n++] = ' ';
            else n += nt_utf8_encode(r[x].ch, row + n);
        }
        row[n] = 0;
        if (strstr(row, text)) return YES;
    }
    return NO;
}

- (void)writeStats:(const char *)p
{
    NTSession *s = [wc session];
    NTTermView *v = [wc view];
    char buf[1024];
    sprintf(buf, "core %s\nbytes %lu\nreads %lu\nframes %lu\nscroll_copies %lu\n"
            "draw_client_ms_total %.1f\ndraw_client_ms_max %.1f\nlast_wait_ms %.0f\n",
            NT_VERSION, [s bytesIn], [s readCalls], [v frames], [v copyFrames],
            [v drawTotalMs], [v drawMaxMs], lastWaitMs);
    {
        FILE *f = fopen(p, "w");
        if (f) { fputs(buf, f); fclose(f); chmod(p, 0666); }
    }
}

- (void)sendKey:(char *)args
{
    char *name = strtok(args, " "), *mods = strtok(0, " ");
    nt_term *t = [[wc session] term];
    char buf[64];
    int i, key = -1, m = 0, n;
    unsigned int ch = 0;

    if (!name) { [self fail:"key needs a name"]; return; }
    if (mods) {
        if (strstr(mods, "shift")) m |= NT_MOD_SHIFT;
        if (strstr(mods, "ctrl")) m |= NT_MOD_CTRL;
        if (strstr(mods, "meta")) m |= NT_MOD_META;
    }
    for (i = 0; keyNames[i].name; i++) if (strcmp(name, keyNames[i].name) == 0) key = keyNames[i].key;
    if (key < 0 && name[0] == 'f' && atoi(name + 1) >= 1 && atoi(name + 1) <= 20) key = NT_KEY_F1 + atoi(name + 1) - 1;
    if (key < 0 && strlen(name) == 1) { key = NT_KEY_CHAR; ch = (unsigned char)name[0]; }
    if (key < 0 && strcmp(name, "space") == 0) { key = NT_KEY_CHAR; ch = ' '; }
    if (key < 0) { [self fail:"unknown key name"]; return; }
    n = nt_key(t, key, ch, m, buf, sizeof(buf));
    if (n > 0) [[wc session] write:buf length:n];
}

/* The layout dump of every window (format in NTTestHook.h). */
- (NSMutableData *)layoutData
{
    NSArray *a = [[NSApp delegate] controllers];
    NSMutableData *d = [NSMutableData data];
    int i, cur = wc ? (int)[a indexOfObjectIdenticalTo:wc] : -1;
    char buf[64];

    if (cur >= 0 && cur != (int)NSNotFound) sprintf(buf, "%d", cur);
    else strcpy(buf, "none");
    NTLayoutPrintf(d, "windows %d current %s\n", (int)[a count], buf);
    for (i = 0; i < (int)[a count]; i++) [[a objectAtIndex:i] appendLayout:d windowIndex:i];
    return d;
}

- (int)writeData:(NSData *)d to:(const char *)p
{
    FILE *f = fopen(p, "w");
    if (!f) return -1;
    fwrite([d bytes], 1, [d length], f);
    fclose(f);
    chmod(p, 0666);
    return 0;
}

/* P<n> or <n>: the pane id; 0 when it is not one. */
static int paneIdOf(const char *s)
{
    if (*s == 'P') s++;
    return (*s >= '1' && *s <= '9') ? atoi(s) : 0;
}

- (int)count:(int)kind
{
    if (kind == 0) return [[[NSApp delegate] controllers] count];
    if (!wc) return 0;
    if (kind == 1) return [wc tabCount];
    return [[wc activeTree] paneCount];
}

/* -[NSMenu performKeyEquivalent:] on the main menu does not look into the submenus (OPENSTEP
   4.2: it gives NO for Shell > New Tab), while a real Command key reaches every submenu item.
   So ask the menu, then each submenu in turn, depth first. */
static BOOL menuKeyEquiv(NSMenu *m, NSEvent *ev)
{
    NSArray *a = [m itemArray];
    int i;
    if ([m performKeyEquivalent:ev]) return YES;
    for (i = 0; i < (int)[a count]; i++) {
        id it = [a objectAtIndex:i];
        if ([it hasSubmenu] && [[it target] isKindOfClass:[NSMenu class]] && menuKeyEquiv([it target], ev))
            return YES;
    }
    return NO;
}

/* A Command key event as test/KEYS.txt measured it, to the main menu. */
- (int)keyEquiv:(char *)rest
{
    char *ch = strtok(rest, " "), *mod = strtok(0, " "), msg[200];
    unichar c;
    unsigned int flags = NSCommandKeyMask;
    NSEvent *ev;
    NSString *str;
    BOOL done;

    if (!ch || strlen(ch) != 1) { [self fail:"keyequiv needs one CHAR [shift]"]; return NT_VERB_STOP; }
    if (mod && strcmp(mod, "shift") == 0) flags |= NSShiftKeyMask | NSAlphaShiftKeyMask;
    else if (mod) { [self fail:"keyequiv: the modifier is shift"]; return NT_VERB_STOP; }
    c = (unsigned char)ch[0];
    str = [NSString stringWithCharacters:&c length:1];
    ev = [NSEvent keyEventWithType:NSKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0
        windowNumber:[[wc window] windowNumber] context:[NSApp context]
        characters:str charactersIgnoringModifiers:str isARepeat:NO keyCode:0];
    done = menuKeyEquiv([NSApp mainMenu], ev);
    sprintf(msg, "keyequiv %s%s: performKeyEquivalent: gives %s", ch, mod ? " shift" : "", done ? "YES" : "NO");
    [self log:msg];
    if (!done) { [self fail:msg]; return NT_VERB_STOP; }
    return NT_VERB_GO;
}

/* libsys (no header): prints every block of every malloc zone to stdout,
   "add 0xADDR size 0xSIZE free 0|1 ..." (measured in M5.2). */
extern void _NXMallocDumpZones(void);

/* The heap: bytes and count of the in-use blocks of every zone. -1 when the walk failed. */
- (int)heapBytes:(unsigned long *)bytes chunks:(unsigned long *)chunks
{
    char p[1100], line[256];
    unsigned long addr, size;
    int fd, save, fr;
    FILE *f;

    *bytes = *chunks = 0;
    sprintf(p, "%s/hook.heap", dir);
    fflush(stdout);
    fd = open(p, O_WRONLY | O_CREAT | O_TRUNC, 0666);
    if (fd < 0) return -1;
    save = dup(1);
    if (save < 0) { close(fd); return -1; }
    dup2(fd, 1);
    close(fd);
    /* fd 1 comes back even when the walk raises */
    NS_DURING
        _NXMallocDumpZones();
        fflush(stdout);
    NS_HANDLER
        fflush(stdout);
        dup2(save, 1);
        close(save);
        unlink(p);
        [localException raise];
    NS_ENDHANDLER
    dup2(save, 1);
    close(save);
    f = fopen(p, "r");
    if (!f) { unlink(p); return -1; }
    while (fgets(line, sizeof(line), f))
        if (sscanf(line, "add 0x%lx size 0x%lx free %d", &addr, &size, &fr) == 3 && fr == 0) {
            *bytes += size;
            (*chunks)++;
        }
    fclose(f);
    unlink(p);
    return *chunks > 0 ? 0 : -1;
}

/* The mem line (format in NTTestHook.h), without the newline. */
- (void)memLine:(char *)buf heap:(unsigned long)heap chunks:(unsigned long)chunks
{
    struct task_basic_info ti;
    unsigned int n = TASK_BASIC_INFO_COUNT;
    NSArray *a = [[NSApp delegate] controllers];
    int i, j, k, panes = 0, len;
    char hist[2048];

    memset(&ti, 0, sizeof(ti));
    task_info(task_self(), TASK_BASIC_INFO, (task_info_t)&ti, &n);
    hist[0] = 0;
    len = 0;
    for (i = 0; i < (int)[a count]; i++) {
        NTWindowController *c = [a objectAtIndex:i];
        for (j = 0; j < [c tabCount]; j++) {
            NTPaneTree *tr = [c treeAtIndex:j];
            for (k = 0; k < [tr paneCount]; k++) {
                nt_term *t = [[[tr paneAtIndex:k] session] term];
                panes++;
                if (len < (int)sizeof(hist) - 16)
                    len += sprintf(hist + len, "%s%d", len ? "," : "", t ? nt_history_count(t) : -1);
            }
        }
    }
    sprintf(buf, "t %.1f heap %lu chunks %lu rss %lu vsz %lu panes %d hist %s", NTNow() - t0, heap, chunks,
            (unsigned long)ti.resident_size, (unsigned long)ti.virtual_size, panes, len ? hist : "-");
}

/* mem, mem-mark, expect-mem (NTTestHook.h). NT_VERB_NOTMINE for other verbs. */
- (int)memVerb:(const char *)verb rest:(char *)rest
{
    unsigned long heap, chunks;
    char msg[2600], p[1100];
    long grew;
    FILE *f;

    if (strcmp(verb, "mem") != 0 && strcmp(verb, "mem-mark") != 0 && strcmp(verb, "expect-mem") != 0)
        return NT_VERB_NOTMINE;
    if (strcmp(verb, "mem") == 0 && !*rest) { [self fail:"mem needs PATH"]; return NT_VERB_STOP; }
    if (strcmp(verb, "expect-mem") == 0 && (atoi(rest) <= 0 || !memMarked)) {
        [self fail:"expect-mem needs MAXKB > 0 and a mem-mark before it"];
        return NT_VERB_STOP;
    }
    if ([self heapBytes:&heap chunks:&chunks] < 0) {
        [self fail:"the heap walk (_NXMallocDumpZones) gave no block"];
        return NT_VERB_STOP;
    }
    if (strcmp(verb, "mem") == 0) {
        [self memLine:msg heap:heap chunks:chunks];
        [self absPath:rest into:p];
        f = fopen(p, "a");
        if (!f) { sprintf(msg, "cannot write %.600s: errno %d", p, errno); [self fail:msg]; return NT_VERB_STOP; }
        fprintf(f, "%s\n", msg);
        fclose(f);
        chmod(p, 0666);
        [self log:msg];
    } else if (strcmp(verb, "mem-mark") == 0) {
        memMark = heap;
        memMarked = 1;
        sprintf(msg, "mem-mark: heap %lu chunks %lu", heap, chunks);
        [self log:msg];
    } else {
        grew = (long)heap - (long)memMark;
        sprintf(msg, "heap grew %ld KB since mem-mark (mark %lu, now %lu, chunks %lu; at most %d KB)",
                grew / 1024, memMark, heap, chunks, atoi(rest));
        if (grew > (long)atoi(rest) * 1024) { [self fail:msg]; return NT_VERB_STOP; }
        [self log:msg];
    }
    return NT_VERB_GO;
}

/* Run one line. Returns NO when the test has stopped. */
- (BOOL)exec:(char *)line
{
    char *verb, *rest, *raw, verbBuf[64], msg[700];
    int n;

    while (*line == ' ' || *line == '\t') line++;
    if (!*line || *line == '#') return YES;
    sprintf(msg, "line %d: %.600s", pc, line);
    [self log:msg];
    for (n = 0; line[n] && line[n] != ' ' && n < 63; n++) verbBuf[n] = line[n];
    verbBuf[n] = 0;
    verb = verbBuf;
    rest = line + n;
    raw = *rest == ' ' ? rest + 1 : rest;   /* for the category verbs */
    /* send and paste keep the spaces after the one that ends the verb */
    if (strcmp(verb, "send") == 0 || strcmp(verb, "paste") == 0) { if (*rest == ' ') rest++; }
    else while (*rest == ' ') rest++;
    verbStart = NTNow();

    if (!wc && strcmp(verb, "pause") != 0 && strcmp(verb, "wait-gone") != 0 &&
        strcmp(verb, "expect-closed") != 0 && strcmp(verb, "expect-reaped") != 0 &&
        strcmp(verb, "wait-count") != 0 && strcmp(verb, "dump-layout") != 0 &&
        strcmp(verb, "allow-exit") != 0 && strcmp(verb, "newwindow") != 0 &&
        strcmp(verb, "window") != 0 && strcmp(verb, "confirm-next") != 0 &&
        strcmp(verb, "expect-confirm") != 0 && strcmp(verb, "expect-alert") != 0 &&
        strcmp(verb, "fail-next-spawn") != 0 && strcmp(verb, "quit") != 0) {
        [self fail:"the window is closed: only pause, wait-gone, expect-closed, expect-reaped, "
            "wait-count, dump-layout, allow-exit, newwindow, window, confirm-next, expect-confirm, "
            "expect-alert, fail-next-spawn and quit are allowed"];
        return NO;
    }
    if (strcmp(verb, "expect-pending") == 0) {
        unsigned int p = [[wc session] pendingBytes];
        if (p == 0) { [self fail:"no pending bytes: the pty input queue is not full"]; return NO; }
        sprintf(msg, "pending %u bytes", p);
        [self log:msg];
    } else if (strcmp(verb, "close") == 0) {
        NTWindowController *c = [[wc retain] autorelease];
        int serial = confirmSerial, was = closedByVerb;
        closedByVerb = 1;
        sprintf(msg, "close: shell pid %d, master fd %d", [[c session] pid], [[c session] masterFd]);
        [self log:msg];
        /* windowClosed: lets go of the controller (the app delegate frees it when this event ends) */
        [[c window] performClose:nil];
        if ([[c window] isVisible] && confirmSerial != serial && !lastConfirmAnswer) {
            closedByVerb = was;
            [self log:"close: cancelled by the confirm; the window stays"];
            return !finished;
        }
        if ([[c window] isVisible]) { [self fail:"the window did not close"]; return NO; }
        if (wc == c) [self setController:nil];
    } else if (strcmp(verb, "wait-gone") == 0) {
        double secs = atof(rest);
        if (secs <= 0 || nClosed == 0) { [self fail:"wait-gone needs SECS and a closed shell before it"]; return NO; }
        deadline = verbStart + secs;
        state = W_GONE;
        [self check];
    } else if (strcmp(verb, "expect-closed") == 0) {
        int i;
        if (nClosed == 0) { [self fail:"expect-closed needs a closed shell before it"]; return NO; }
        for (i = 0; i < nClosed; i++) {
            if (closedFds[i] < 0) continue;
            if (fcntl(closedFds[i], F_GETFD, 0) != -1 || errno != EBADF) {
                sprintf(msg, "master fd %d of closed shell pid %d is still open", closedFds[i], closedPids[i]);
                [self fail:msg];
                return NO;
            }
            sprintf(msg, "master fd %d (shell pid %d) is closed", closedFds[i], closedPids[i]);
            [self log:msg];
        }
    } else if (strcmp(verb, "expect-reaped") == 0) {
        union wait st;
        int r, i, pid;
        if (nClosed == 0) { [self fail:"expect-reaped needs a closed shell before it"]; return NO; }
        if (*rest && atoi(rest) != nClosed) {
            sprintf(msg, "%d shells closed so far, not %d", nClosed, atoi(rest));
            [self fail:msg];
            return NO;
        }
        for (i = 0; i < nClosed; i++) {
            pid = closedPids[i];
            if (pid <= 0) continue;
            r = wait4(pid, &st, WNOHANG, 0);
            if (r == pid) sprintf(msg, "shell pid %d was a zombie: the app did not reap it", pid);
            else if (r == 0) sprintf(msg, "shell pid %d has not exited", pid);
            else if (r < 0 && errno != ECHILD) sprintf(msg, "wait4 on pid %d: errno %d", pid, errno);
            else msg[0] = 0;
            if (msg[0]) { [self fail:msg]; return NO; }
            sprintf(msg, "shell pid %d was reaped by the app", pid);
            [self log:msg];
        }
    } else if (strcmp(verb, "pause") == 0) {
        double secs = atof(rest);
        if (secs <= 0) { [self fail:"pause needs SECS > 0"]; return NO; }
        deadline = verbStart + secs;
        state = W_PAUSE;
    } else if (strcmp(verb, "send") == 0) {
        char *s = strcpy((char *)malloc(strlen(rest) + 1), rest);
        n = NTTestUnescape(s);
        [[wc session] write:s length:n];
        free(s);
    } else if (strcmp(verb, "paste") == 0) {
        /* the path of Command-V: -[NTTermView pasteString:] */
        char *s = strcpy((char *)malloc(strlen(rest) + 1), rest);
        NSString *str;
        n = NTTestUnescape(s);
        str = [[NSString alloc] initWithData:[NSData dataWithBytes:s length:n] encoding:NSUTF8StringEncoding];
        free(s);
        if (!str) { [self fail:"paste: the text is not UTF-8"]; return NO; }
        [[wc view] pasteString:str];
        [str release];
    } else if (strcmp(verb, "key") == 0) {
        char tmp[256];
        strncpy(tmp, rest, 255); tmp[255] = 0;
        [self sendKey:tmp];
    } else if (strcmp(verb, "wait-idle") == 0) {
        int ms = atoi(rest);
        if (ms <= 0) { [self fail:"wait-idle needs MS > 0"]; return NO; }
        idleSecs = ms / 1000.0;
        deadline = verbStart + (idleSecs * 10 > 30 ? idleSecs * 10 : 30);
        state = W_IDLE;
    } else if (strcmp(verb, "wait-text") == 0) {
        char *sp = strrchr(rest, ' ');
        double secs = sp ? atof(sp + 1) : 0;
        if (!sp || secs <= 0) { [self fail:"wait-text needs TEXT SECS"]; return NO; }
        n = sp - rest;
        if (n > (int)sizeof(waitText) - 1) n = sizeof(waitText) - 1;
        memcpy(waitText, rest, n);
        waitText[n] = 0;
        NTTestUnescape(waitText);
        deadline = verbStart + secs;
        state = W_TEXT;
        [self check];
    } else if (strcmp(verb, "resize") == 0) {
        int c = 0, r = 0;
        if (sscanf(rest, "%d %d", &c, &r) != 2 || c < 1 || r < 1) { [self fail:"resize needs COLS ROWS"]; return NO; }
        [wc setCols:c rows:r];
        /* With splits the layout dump checks the panes. */
        if ([[wc activeTree] paneCount] == 1 &&
            (nt_cols([[wc session] term]) != c || nt_rows([[wc session] term]) != r)) {
            sprintf(msg, "window resize gave %dx%d, not %dx%d", nt_cols([[wc session] term]),
                    nt_rows([[wc session] term]), c, r);
            [self fail:msg];
            return NO;
        }
    } else if (strcmp(verb, "dump") == 0) {
        char p[1100];
        [[wc view] drawFrameNow];
        [self absPath:rest into:p];
        if ([self writeDump:p]) { sprintf(msg, "cannot write %.600s: errno %d", p, errno); [self fail:msg]; return NO; }
    } else if (strcmp(verb, "dump-view") == 0) {
        char p[1100];
        [[wc view] drawFrameNow];
        [self absPath:rest into:p];
        if ([self writeViewDump:p]) { sprintf(msg, "cannot write %.600s: errno %d", p, errno); [self fail:msg]; return NO; }
    } else if (strcmp(verb, "stats") == 0) {
        char p[1100];
        [self absPath:rest into:p];
        [self writeStats:p];
    } else if (strcmp(verb, "quit") == 0) {
        [self pass:YES];
        return NO;
    } else if (strcmp(verb, "dump-layout") == 0) {
        char p[1100], q[1100];
        NSMutableData *d = [self layoutData];
        [self absPath:rest into:p];
        sprintf(q, "%s/hook.layout", dir);
        if ([self writeData:d to:p] || [self writeData:d to:q]) {
            sprintf(msg, "cannot write %.600s: errno %d", p, errno);
            [self fail:msg];
            return NO;
        }
    } else if (strcmp(verb, "dump-pane") == 0) {
        char id[32], file[1024], p[1100];
        NTPane *pane;
        if (sscanf(rest, "%31s %1023s", id, file) != 2 || !paneIdOf(id)) {
            [self fail:"dump-pane needs ID PATH"];
            return NO;
        }
        pane = [wc paneWithId:paneIdOf(id)];
        if (!pane) { sprintf(msg, "dump-pane: no pane %.20s in the hook's window", id); [self fail:msg]; return NO; }
        [[pane view] drawFrameNow];
        [self absPath:file into:p];
        n = nt_dump([[pane session] term], 0, 0) + 1;
        {
            char *buf = (char *)malloc(n);
            FILE *f;
            nt_dump([[pane session] term], buf, n);
            f = fopen(p, "w");
            if (f) { fputs(buf, f); fclose(f); chmod(p, 0666); }
            free(buf);
            if (!f) { sprintf(msg, "cannot write %.600s: errno %d", p, errno); [self fail:msg]; return NO; }
        }
    } else if (strcmp(verb, "wait-count") == 0) {
        char kind[32];
        double secs = 0;
        if (sscanf(rest, "%31s %d %lf", kind, &countN, &secs) != 3 || secs <= 0 || countN < 0) {
            [self fail:"wait-count needs windows|tabs|panes N SECS"];
            return NO;
        }
        if (strcmp(kind, "windows") == 0) countKind = 0;
        else if (strcmp(kind, "tabs") == 0) countKind = 1;
        else if (strcmp(kind, "panes") == 0) countKind = 2;
        else { [self fail:"wait-count: windows, tabs or panes"]; return NO; }
        deadline = verbStart + secs;
        state = W_COUNT;
        [self check];
    } else if (strcmp(verb, "allow-exit") == 0) {
        allowExit = 1;
    } else if (strcmp(verb, "confirm-next") == 0) {
        if (strcmp(rest, "yes") == 0) confirmNext = 1;
        else if (strcmp(rest, "no") == 0) confirmNext = 0;
        else { [self fail:"confirm-next needs yes or no"]; return NO; }
    } else if (strcmp(verb, "expect-confirm") == 0) {
        int armed = confirmNext, since = confirmsSince;
        confirmNext = -1;
        confirmsSince = 0;
        if (!*rest) { [self fail:"expect-confirm needs TEXT or none"]; return NO; }
        if (armed >= 0) {
            sprintf(msg, "confirm-next %s was not used: no confirm came", armed ? "yes" : "no");
            [self fail:msg];
            return NO;
        }
        if (strcmp(rest, "none") == 0) {
            if (since > 0) { sprintf(msg, "a confirm came: \"%.250s\"", lastConfirm); [self fail:msg]; return NO; }
        } else if (since == 0) {
            [self fail:"no confirm came since the last expect-confirm"];
            return NO;
        } else if (!strstr(lastConfirm, rest)) {
            sprintf(msg, "the confirm \"%.250s\" does not hold \"%.250s\"", lastConfirm, rest);
            [self fail:msg];
            return NO;
        }
    } else if (strcmp(verb, "expect-alert") == 0) {
        int since = alertsSince;
        alertsSince = 0;
        if (!*rest) { [self fail:"expect-alert needs TEXT"]; return NO; }
        if (since == 0) { [self fail:"no alert came since the last expect-alert"]; return NO; }
        if (!strstr(lastAlert, rest)) {
            sprintf(msg, "the alert \"%.250s\" does not hold \"%.250s\"", lastAlert, rest);
            [self fail:msg];
            return NO;
        }
    } else if (strcmp(verb, "fail-next-spawn") == 0) {
        [NTSession failNextSpawn];
    } else if (strcmp(verb, "raise") == 0) {
        [NSException raise:NSInternalInconsistencyException format:@"the raise verb (test only)"];
    } else if (strcmp(verb, "findpanel-close") == 0) {
        NSPanel *fp = [[NTFindPanel sharedPanel] panel];
        if (!fp || ![fp isVisible]) { [self fail:"findpanel-close: the Find panel is not on screen"]; return NO; }
        [fp performClose:nil];
    } else if ((n = [self memVerb:verb rest:rest]) != NT_VERB_NOTMINE) {
        if (n == NT_VERB_STOP) return NO;
    } else if (strcmp(verb, "keyequiv") == 0) {
        char tmp[64];
        strncpy(tmp, rest, 63);
        tmp[63] = 0;
        if ([self keyEquiv:tmp] == NT_VERB_STOP) return NO;
    } else {
        int r = [self viewVerb:verb rest:raw];
        if (r == NT_VERB_NOTMINE) r = [self inputVerb:verb rest:raw];
        if (r == NT_VERB_NOTMINE) r = [self findVerb:verb rest:raw];
        if (r == NT_VERB_NOTMINE) r = [self tabsVerb:verb rest:raw];
        if (r == NT_VERB_NOTMINE) r = [self panesVerb:verb rest:raw];
        if (r == NT_VERB_NOTMINE) r = [self prefsVerb:verb rest:raw];
        if (r == NT_VERB_NOTMINE) r = [self applyVerb:verb rest:raw];
        if (r == NT_VERB_NOTMINE) r = [self panelVerb:verb rest:raw];
        if (r == NT_VERB_NOTMINE) { [self fail:"unknown verb"]; return NO; }
        if (r == NT_VERB_STOP) return NO;
    }
    return !finished;
}

/* An exception in a verb or a wait fails the test at once. Without this the timer
   (-[NSConcreteTimer fire]) or the event loop drops it, pc is already past the line,
   and the test waits for nothing until the guitest deadline (M5.2). */
- (void)failException:(NSException *)e
{
    char msg[700];
    sprintf(msg, "exception %.200s: %.400s", [[e name] cString], [[e reason] cString]);
    [self fail:msg];
}

- (void)stepBody
{
    while (!finished && state == W_NONE && pc < nlines) {
        char *line = lines[pc++];
        if (![self exec:line]) return;
    }
    if (!finished && state == W_NONE && pc >= nlines) [self pass:NO];
}

- (void)step
{
    NS_DURING
        [self stepBody];
    NS_HANDLER
        [self failException:localException];
    NS_ENDHANDLER
}

- (void)checkBody
{
    double now = NTNow();
    char msg[700];

    if (finished) return;
    if (!wc && (state == W_TEXT || state == W_IDLE || state == W_PBOARD || state == W_PROBE)) {
        [self fail:"the window closed during a wait on its screen"];
        return;
    }
    if (state == W_TEXT) {
        if ([self screenHas:waitText]) {
            /* the time until the window server has drawn it, not only the core */
            [[wc view] drawFrameNow];
            PSWait();
            lastWaitMs = (NTNow() - verbStart) * 1000.0;
            sprintf(msg, "wait-text found after %.0f ms", lastWaitMs);
            [self log:msg];
            state = W_NONE;
            [self step];
        } else if (now > deadline) {
            sprintf(msg, "wait-text timeout: \"%.400s\" not on the screen after %.1f s", waitText, now - verbStart);
            [self fail:msg];
        }
    } else if (state == W_IDLE) {
        double last = [[wc session] lastDataTime];
        if (last < verbStart) last = verbStart;
        if (now - last >= idleSecs) {
            lastWaitMs = (now - verbStart) * 1000.0;
            state = W_NONE;
            [self step];
        } else if (now > deadline) {
            sprintf(msg, "wait-idle timeout: output did not stop for %.0f ms in %.0f s",
                    idleSecs * 1000, now - verbStart);
            [self fail:msg];
        }
    } else if (state == W_GONE) {
        int i, alive = 0;
        for (i = 0; i < nClosed && !alive; i++)
            if (closedPids[i] > 0 && !(kill(closedPids[i], 0) < 0 && errno == ESRCH)) alive = closedPids[i];
        if (!alive) {
            sprintf(msg, "wait-gone: %d closed shell(s) gone after %.0f ms", nClosed, (now - verbStart) * 1000.0);
            [self log:msg];
            state = W_NONE;
            [self step];
        } else if (now > deadline) {
            sprintf(msg, "wait-gone timeout: shell pid %d still in the process table after %.1f s",
                    alive, now - verbStart);
            [self fail:msg];
        }
    } else if (state == W_COUNT) {
        static const char *kinds[] = { "windows", "tabs", "panes" };
        int have = [self count:countKind];
        if (have == countN) {
            sprintf(msg, "wait-count: %s %d after %.0f ms", kinds[countKind], have, (now - verbStart) * 1000.0);
            [self log:msg];
            state = W_NONE;
            [self step];
        } else if (now > deadline) {
            sprintf(msg, "wait-count timeout: %s %d, not %d, after %.1f s", kinds[countKind], have, countN,
                    now - verbStart);
            [self fail:msg];
        }
    } else if (state == W_PBOARD) {
        if ([self pboardWaitDone]) {
            sprintf(msg, "wait-pboard done after %.0f ms", (now - verbStart) * 1000.0);
            [self log:msg];
            state = W_NONE;
            [self step];
        } else if (now > deadline) {
            sprintf(msg, "wait-pboard timeout: \"%.400s\" not on the pasteboard after %.1f s",
                    waitText, now - verbStart);
            [self fail:msg];
        }
    } else if (state == W_PAUSE) {
        if (now >= deadline) { state = W_NONE; [self step]; }
    } else if (state == W_PROBE && now > deadline) {
        [self fail:"probe key timeout: no key reached the view"];
    }
}

- (void)check
{
    NS_DURING
        [self checkBody];
    NS_HANDLER
        [self failException:localException];
    NS_ENDHANDLER
}

- (void)tick:(NSTimer *)tm
{
    char p[1100];
    sprintf(p, "%s/hook.quit", dir);
    if (access(p, 0) == 0) {
        unlink(p);
        [self log:"hook.quit seen"];
        if (!finished) [self fail:"stopped by hook.quit before the verbs ended"];
        terminating = 1;
        [timer invalidate];
        [timer release];
        timer = nil;
        [NSApp terminate:nil];
        return;
    }
    [self check];
}

- (void)begin
{
    NSRect f = [[wc window] frame], s = [[NSScreen mainScreen] frame];
    NSRect c = [NSWindow contentRectForFrameRect:f styleMask:[[wc window] styleMask]];
    NSSize cell = [[wc view] cellSize];
    char buf[360];

    sprintf(buf, "pid %d\nwindow %d %d %d %d\nscreen %d %d\ncontent %d %d %d %d\ncell %d %d\n", getpid(),
            (int)f.origin.x, (int)f.origin.y, (int)f.size.width, (int)f.size.height,
            (int)s.size.width, (int)s.size.height,
            (int)c.origin.x, (int)c.origin.y, (int)c.size.width, (int)c.size.height,
            (int)cell.width, (int)cell.height);
    [self fileNamed:"hook.ready" text:buf];
    timer = [[NSTimer scheduledTimerWithTimeInterval:TICK target:self selector:@selector(tick:)
        userInfo:nil repeats:YES] retain];
    if (nlines < 0) { [self fail:"cannot read the command file"]; return; }
    if (getenv("NEXTERM_TEST_PROBE")) {
        state = W_PROBE;
        deadline = NTNow() + PROBE_SECS;
        [[wc view] setProbeTarget:self];
        [self log:"waiting for the probe key"];
        return;
    }
    [self step];
}

- (void)probeKeyArrived:(NSString *)what
{
    char buf[200];
    if (finished || state != W_PROBE) return;
    sprintf(buf, "probe key %.150s", [what cString]);
    [self log:buf];
    strcat(buf, "\n");
    [self fileNamed:"hook.probe" text:buf];
    state = W_NONE;
    [self step];
}

- (void)sessionData
{
    if (state == W_TEXT) [self check];
}

- (void)sessionEnded
{
    if (!finished && !allowExit) [self fail:"the shell exited before the verbs ended"];
}

/* ------------------------------------------------------------ NTAlert observer */

static void textOf(NSString *t, char *buf, int n)
{
    const char *c = [t cString];
    strncpy(buf, c ? c : "", n - 1);
    buf[n - 1] = 0;
}

- (int)confirmAnswerFor:(NSString *)text
{
    int a = confirmNext;
    char msg[400];

    textOf(text, lastConfirm, sizeof(lastConfirm));
    confirmSerial++;
    confirmsSince++;
    confirmNext = -1;
    if (a >= 0) {
        lastConfirmAnswer = a;
        sprintf(msg, "confirm: \"%.300s\" answered %s (confirm-next)", lastConfirm, a ? "yes" : "no");
        [self log:msg];
    }
    return a;
}

- (void)confirmWillShow:(NSString *)text
{
    char msg[400];
    sprintf(msg, "confirm shown: \"%.300s\"", lastConfirm);
    [self log:msg];
}

- (void)confirmShown:(NSString *)text answer:(BOOL)yes
{
    lastConfirmAnswer = yes;
    [self log:yes ? "confirm answered: yes" : "confirm answered: no"];
}

- (void)alertShown:(NSString *)text
{
    char msg[400];
    textOf(text, lastAlert, sizeof(lastAlert));
    alertSerial++;
    alertsSince++;
    sprintf(msg, "alert: \"%.300s\"", lastAlert);
    [self log:msg];
}

- (BOOL)keepsAppAlive { return closedByVerb != 0 || allowExit != 0; }
- (BOOL)skipsQuitConfirm { return terminating != 0; }
- (NTWindowController *)controller { return wc; }

- (void)setController:(NTWindowController *)c
{
    [c retain];
    [wc release];
    wc = c;
}

- (void)shellClosedPid:(int)pid fd:(int)fd
{
    char msg[100];
    if (nClosed >= NT_MAX_CLOSED) {
        /* wait-gone, expect-closed and expect-reaped would skip this shell: fail, do not drop it */
        sprintf(msg, "more than %d closed shells: pid %d is not recorded", NT_MAX_CLOSED, pid);
        [self fail:msg];
        return;
    }
    closedPids[nClosed] = pid;
    closedFds[nClosed] = fd;
    nClosed++;
    sprintf(msg, "shell closed: pid %d, master fd %d", pid, fd);
    [self log:msg];
}

/* A window closed. The hook lets go of it when it is the hook's window. A close that
   the close verb did not ask for fails the test, unless allow-exit came first. */
- (void)windowClosed:(NTWindowController *)c
{
    if (c != wc) return;
    [self setController:nil];
    if (!closedByVerb && !allowExit && !finished) [self fail:"the window closed before the verbs ended"];
}

@end

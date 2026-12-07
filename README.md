# openstep-nexterm

NeXTerm.app is a terminal emulator for OPENSTEP 4.2 (Intel). This is version 1.0.

NeXTerm emulates a subset of xterm-256color. A window holds tabs, and a tab holds split panes.
Each pane runs a shell on its own pseudo-terminal. NeXTerm shows 256 colours and truecolor.
It has scrollback, selection, Copy and Paste, Services, file drag, mouse reports and a Find panel.
Profiles and themes set the font, the colours and the other settings. The Preferences panel edits them.
bash, vim, less, top, nano, tmux and htop run in it. Claude Code ([openstep-claude](https://github.com/cunderw/openstep-claude)) also runs in it.

## Screenshots

![A NeXTerm window with three tabs; the active tab has four panes: cal, vim, less and ls](docs/tabs-splits.png)

One window with three tabs. The active tab has four split panes.

| Paper | Tokyo Night |
|---|---|
| ![vim with syntax colours and the colours 0-15 in the Paper theme](docs/theme-paper.png) | ![vim with syntax colours and the colours 0-15 in the Tokyo Night theme](docs/theme-tokyonight.png) |

vim and the colours 0-15 in two themes.

![The Preferences panel with the settings of the Default profile](docs/preferences.png)

The Preferences panel edits the profiles.

![The Info panel with the app icon, the name and Version 1.0](docs/info-panel.png)

The Info panel shows the app icon and the version.

## Requirements

- OPENSTEP 4.2 for Intel, with the Developer tools (`cc`, `gnumake`, `app.make`).
- A termcap or terminfo entry for `xterm-256color`. The `install.sh` of
  [openstep-dotfiles](https://github.com/cunderw/openstep-dotfiles) adds the termcap entries.
  Without an entry, set the profile's TERM to `vt100`.
- Optional: bash, vim, less, top, nano, tmux and htop from [openstep-pkg](https://github.com/cunderw/openstep-pkg).
  The OPENSTEP shells and tools also run in NeXTerm.

## Build and install

### With openstep-qemu-env

[openstep-qemu-env](https://github.com/cunderw/openstep-qemu-env) runs OPENSTEP in QEMU and controls the guest from the Mac.
The scripts need its checkout next to this repository, or `NEXTERM_QEMU_ENV` set to its folder.
Build in a build VM. Then install the app into a VM.

```
tools/guest-build.sh -vm VM -dir NAME tools          # tools/ntrec and tools/nxlaunch in /me/nexterm-NAME
tools/guest-build.sh -vm VM -dir NAME app            # app/NeXTerm.app (gnumake, app.make) against core/
tools/install.sh -from VM -dir NAME -to TARGET       # into /LocalApps of TARGET
```

- `-vm` and `-to` are required. `-vm user` and `-to user` name the user's VM (`openstep42.img`).
  Any other value names a build VM (`vms/VM` in openstep-qemu-env).
  Without `-vm` or `-to`, the scripts stop with a usage error (exit 64) before they contact a VM.
- `-dir NAME` names the guest folder `/me/nexterm-NAME`. The default is the name of this repository or worktree.
- The `app` target removes the old objects first, because `app.make` does not rebuild objects after a header change.
  It prints each warning line of `app/build.log`. A clean build prints none.
- The `app` target writes the build stamp `NeXTerm.app/Resources/BUILD`: the commit of the checkout,
  and `dirty` after it when the checkout has changes that are not committed.
- `install.sh` refuses when NeXTerm runs in the target. Quit NeXTerm first.
  It moves the old app to `/private/nexterm-backup/NeXTerm.app.STAMP` in the target.
  It prints the build stamp of the new app, and at the end the command that restores the old app.

### Without openstep-qemu-env

1. Copy the folders `app/` and `core/` of this repository into one folder of the guest, for example `/me/nexterm`.
2. In the guest, build the app:

   ```
   cd /me/nexterm/app
   gnumake
   ```

3. As root, copy the app to `/LocalApps` (make the folder first if it does not exist):

   ```
   cp -r /me/nexterm/app/NeXTerm.app /LocalApps/
   chmod -R a+rX /LocalApps/NeXTerm.app
   ```

4. Open `/LocalApps` in the File Viewer and double-click `NeXTerm.app`.

## Use the app

- **Windows, tabs and panes.** A window holds tabs. A tab holds one pane, or panes in splits. Each pane runs its own shell
  on its own pseudo-terminal. The tab bar shows when a window has two or more tabs; the window then grows by the bar
  height, and the rows stay. A tab label is the title of the tab's active pane (OSC 0 or 2), else the shell name.
  A mark on a hidden tab tells that output came or the bell rang in it. A click on a tab selects it; its close box closes it.
- **Splits.** A split cuts the active pane in two halves; the new pane takes the second half and becomes the active pane.
  A pane smaller than two panes of 20 columns (side by side) or 5 rows (top and bottom) does not split; the app beeps.
  Drag a divider to move it. Each pane has whole cells; a window resize keeps the fraction of each split.
  A click in a pane that is not the active pane only makes it the active pane.
- **Close.** Close (Command-w) closes the active pane. The last pane of a tab closes the tab, and the last tab closes the window.
  When the shell of a pane exits, the pane closes in the same way.
- **Close confirm.** Close, the close box of a tab, Close Window and Quit ask first when a pane that they close runs a program
  (the foreground process group of its pseudo-terminal is not the shell: vim, top, sleep). The panel names the number of panes.
  The panel title is the command: Close or Quit. Return presses Close (or Quit); Cancel keeps everything.
  A pane with an idle shell closes with no question. Close on the only pane of a window asks about the window.
- **No free pseudo-terminal.** When every `/dev/pty` device is in use, a new window, tab or split makes nothing.
  An alert (title NeXTerm) tells why, and the other panes run on.

| Key | Menu item | Action |
|---|---|---|
| Command-n | Shell > New Window | A new 80x24 window, cascaded from the key window |
| Command-t | Shell > New Tab | A new tab with one pane, after the last tab |
| Command-k | Shell > Split Side by Side | Split the active pane with a vertical divider |
| Command-K (Shift) | Shell > Split Top and Bottom | Split the active pane with a horizontal divider |
| Command-w | Shell > Close | Close the active pane (then its tab, then the window) |
| Command-W (Shift) | Windows > Close Window | Close the window, every tab and every pane |
| Command-} | Windows > Next Tab | Select the next tab (round) |
| Command-{ | Windows > Previous Tab | Select the previous tab (round) |
| Command-] | Windows > Next Pane | Make the next pane in the tab active (round) |
| Command-[ | Windows > Previous Pane | Make the previous pane in the tab active (round) |
| Command-, | Info > Preferences... | Open the Preferences panel |
| Command-q | Quit | Quit (it asks when a pane runs a program) |

With the Preferences panel, the Find panel, the Info panel or the colour panel in front, Command-w closes that panel, not a pane.

- **Scrollback.** A pane keeps the lines of its profile's Scrollback setting above the screen (10,000 by default). Shift-Page Up and Shift-Page Down move the view
  one page less one line, on the main screen only. The scroller at the right edge moves the view by line, by page or by the knob.
  Output that arrives while the view is scrolled back does not move the view. A key that sends bytes shows the live screen again.
  On the alternate screen (vim, less), Shift-Page Up goes to the program.
- **Selection.** Drag to select characters. Double-click selects a word, triple-click a line. Shift-click and Shift-drag extend the selection.
  A word is a run of characters other than space and ``"'()[]{}<>|;,`` and the backquote, so a double-click takes a whole path or URL.
  The selection moves with the scrollback. It stays when output writes over it. Resize, a screen switch, eviction of a selected line, RIS, ED 3 and a region scroll that moves selected rows clear it.
- **Copy and Paste.** Copy (Command-c) copies the selection. A selection alone does not copy.
  Paste (Command-v) removes ESC bytes and sends LF and CR LF as CR. Under bracketed paste (`?2004`) it adds the brackets.
  Select All (Command-a) selects from the oldest scrollback line (row 0 on the alternate screen) to the last line that is not blank.
- **Services.** The Services menu gets the selection as a string, and a service can return a string as a paste.
- **File drag.** Drop files from the File Viewer on the window. The app types the names shell-quoted (`'a b'`), each with a space after it.
- **Mouse reports.** When a program sets a mouse mode (`?9`, `?1000`, `?1002`, `?1003`), clicks go to the program
  (encodings X10, `?1005` and `?1006`). Shift-click selects text then. With no mouse mode, the right button shows the menu.
- **Find.** Edit > Find > Find Panel... (Command-f) opens the Find panel: a text field, "Ignore Case" (on at the start),
  Previous and Next. Find Next (Command-g) and Find Previous (Command-d) search the scrollback and the screen
  (on the alternate screen, the screen only). A search starts after the selection, or at the bottom of the screen when
  there is no selection, so a first Find Next gives the oldest hit and a first Find Previous the newest. It wraps around once,
  and a hit can cross a wrapped line. The hit becomes the selection, and the view scrolls to it. No hit gives a beep and "Not found".
  Enter Selection (Command-e) puts the selected text in the Find field. Jump to Selection (Command-j) scrolls to the selection.
- **Info panel.** Info > Info Panel... shows the app icon, the name, the version and a one-line description.

## Profiles, themes and Preferences

A profile is a named set of settings. Each pane uses one profile. The `Default` profile always exists; you cannot
delete or rename it. One profile is the default profile: New Window, New Tab and a split use it.
Shell > New Tab with Profile opens a tab with another profile.

### Profile settings

| Setting | Default | Values | Applies to |
|---|---|---|---|
| Font | Courier 13 (8x16) | a row of the font table (below) | open panes |
| Theme | Classic | a built-in or user theme | open panes |
| Colors | none | overrides on the theme colours (the colour wells) | open panes |
| Scrollback | 10000 | 0-100000 lines (a smaller value drops the oldest lines) | open panes |
| Cursor | Block | Block, Underline, Bar | open panes |
| Blink | off | on, off | open panes |
| Bell | Beep | Beep, Flash, None | open panes |
| Alternate is Meta | on | on: Alternate-key sends ESC then the key | open panes |
| Command | empty | empty: the login shell; else `/bin/sh -c COMMAND` | new panes only |
| TERM | xterm-256color | 1-40 printable characters, no space | new panes only |
| Size | 80 x 24 | 20-300 columns, 5-100 rows | new windows only |

A program's own cursor shape (DECSCUSR) stays until the program sends `ESC [0 q` or a reset (`ESC c`); then the profile's cursor is back.
A theme change replaces the colours that a program set with OSC 4, 10, 11 or 12. A reset (`ESC c`) gives the theme colours again.
A font change keeps the columns and rows of a window with one pane; the window size changes. In a split, the window keeps
its size and each pane takes as many cells as fit. A hidden tab changes when it shows. The window never gets smaller
than the minimum size of a hidden tab.
Ohlfs has no bold face. At Ohlfs 16, bold text draws the regular face two times, 1 px apart. At the smaller Ohlfs sizes,
bold text looks the same as regular text.
A new window is clamped to the screen (the columns first, then the rows).
Open panes follow a renamed profile. When you delete a profile, its open panes take the default profile at once.

Font table (`test/FONTS.txt`). Only these rows are fixed pitch on OPENSTEP 4.2. The cell is the measured screen font advance and line height.

| Family | Sizes and cells |
|---|---|
| Courier | 10 (6x14), 11 (7x14), 12 (7x16), 13 (8x16), 14 (9x18), 16 (10x18), 18 (11x21) |
| Ohlfs | 9 (5x14), 10 (6x14), 12 (8x18), 16 (11x21) |

### The Preferences panel

Info > Preferences... (Command-,) opens the panel. Each change applies at once and is saved at once. There is no Apply button.

- **Profile** selects the profile that the panel edits. **New** makes "Untitled" (then "Untitled 2" and so on), a copy of the
  default profile. **Duplicate** makes "NAME copy", a copy of the selected profile. **Delete** deletes the selected profile;
  its panes take the default profile. **Make Default** makes the selected profile the default profile.
  Delete is disabled for `Default` and for the default profile. Make Default is disabled for the default profile.
- **Name** renames the selected profile (1-40 printable characters, unique). It is disabled for `Default`.
- **Text**: the Font pop-up (the rows of the font table) and Alternate is Meta.
- **Colors**: the Theme pop-up, and colour wells for Text, Background, Cursor, Selection and the 16 colours (Normal 0-7,
  Bright 8-15). A well shows the theme colour, or the profile's override. Click the border of a well to open the colour panel;
  each colour change applies at once. A well changes only the selected profile, never a theme file. **Use Theme Colors**
  removes every override of the profile. A theme with an inverse selection shows its text colour in the Selection well.
- **Terminal**: Scrollback, Cursor, Blink, Bell.
- **New sessions**: Command, TERM, Size (columns x rows). These settings do not change open panes.
- A text field applies its value on Return and when you leave the field (Tab, a click in another field, a profile change,
  the panel close). A value that is not valid (not a number, out of range, a duplicate name) beeps, and the field shows the
  saved value again.

### Themes

| Theme | Look |
|---|---|
| Classic | Light grey (E5E5E5) on black, the xterm colours 0-15, inverse selection. The default theme. |
| Paper | Black on white. Colours 1-15 are darker, so that yellow and white text stay readable on white. |
| Graphite | Black on the OPENSTEP grey (AAAAAA). Colours 0-15 tuned for the grey. |
| Dusk | Soft light grey on a dark blue-grey, with muted colours. |
| Tokyo Night | Light blue-grey (C0CAF5) on a dark blue-black (1A1B26), the "night" colours of Tokyo Night, with no change. |

User themes are files `~/Library/NeXTerm/Themes/NAME.plist`. The app reads the folder at launch and each time the
Preferences panel opens. A user theme with the name of a built-in theme replaces it. A file that does not parse is not
listed. The format is an old-style property list (the built-in themes in `themes/` are examples):

```
/* NeXTerm theme. Colours are #RRGGBB. */
{
    Name = "Paper";                  /* optional: absent = the file name */
    Foreground = "#000000";
    Background = "#FFFFFF";
    Cursor = "#000000";
    CursorText = "#FFFFFF";          /* optional: absent = the cell background */
    Selection = "#B4C8E6";           /* optional: absent or "inverse" = swap the text and background colours */
    SelectionText = "#000000";       /* optional: absent = the cell's text colour */
    Color0 = "#000000"; /* ... */ Color15 = "#FFFFFF";
}
```

A key that is absent keeps the Classic value. The theme sets colours 0-15, the text, background, cursor and selection
colours. Colours 16-255 (the colour cube and the grey ramp) and truecolor do not change. Limits: 64 KB for each file,
200 keys, 255 bytes for each string. Comments (`/* */`, `//`) are allowed.

### Storage

The profiles are in the user defaults domain `NeXTermProfiles` (`defaults read NeXTermProfiles`). It is not the app's
own domain `NeXTerm`, because AppKit writes its own state (for example the colour panel mode) there.
Keys: `NTPrefsVersion` ("1"), `NTProfiles` (one dictionary for each profile, in pop-up order) and `NTDefaultProfile`.
Every value is a string. A missing or bad value takes the default; a value out of range also takes the default.
If the default profile is deleted, `Default` becomes the default profile again.
In test mode (`NEXTERM_TEST` set) the domain is `NeXTermTest`; the app removes it at launch unless the first verb of
the command file is `prefs-keep`.

## Limits

- **No reflow.** A resize does not wrap the lines again. A narrower window cuts the lines, as xterm does.
- **No scroll wheel.** OPENSTEP 4.2 has no wheel events. Use the scroller, or Shift-Page Up and Shift-Page Down.
- **Fonts.** Only Courier and Ohlfs are fixed pitch on OPENSTEP 4.2 (the font table above).
  The fonts use the NEXTSTEP encoding. NeXTerm draws box drawing, block elements, braille and some symbols as paths.
  A character that has no glyph draws as a thin box of the cell width.
- **xterm-256color subset.** `test/SEQUENCES.txt` lists the sequences. `test/REFGAPS.txt` lists the known differences from tmux.

## Speed

Measured in a build VM: QEMU with TCG and `-cpu pentium` on an Apple Silicon Mac (`test/PERF.txt`).
The time is for one full 80x24 frame, with the window server.

| Screen | Median time of one frame |
|---|---|
| vim with syntax colours and line numbers | 6 ms |
| top | 4 to 5 ms |
| Worst case: each cell has its own truecolor text and background colour | 41 ms |
| The 256 colours as backgrounds, each cell its own text colour | 41 ms |

- `cat` of 7.0 MB of worst-case screens ends in about 3 s. The output joins into about 40 frames.
- `cat` of a 202,800-byte text file ends 159 ms after the command (M1.4, `speed` test).

## Memory

Measured in a build VM with the test hook (`test/soak/`). The hook counts the heap bytes in use.

- A full scrollback of 10,000 lines at 80 columns uses about 13 MB.
  Eight tabs with full scrollbacks used 102 MB of heap. The resident size was 114 MB.
- When you close a tab, the app gets the memory of its scrollback back for new use.
  After 7 of the 8 tabs closed, the heap dropped by 89 % of the growth.
  The resident size stays higher (55 to 90 MB), because the allocator keeps its pages.
  OPENSTEP has at most 512 MB of RAM.
- 50 cycles of new tab, split, close, new window and the panels: the heap grew 6 KB.
- About 28 minutes of load (yes, `ls -lR`, vim, top, worst-case screens) with a full scrollback:
  the heap grew 216 bytes, and the resident size did not change (17.8 MB).

## Developer guide

### Layout

| Path | Contents |
|---|---|
| `core/` | C89 terminal core: parser, screen, scrollback, keys, replies, dump. The API is `core/nt.h`. |
| `app/` | Objective-C front end (`NeXTerm.app`): session, view, glyphs, window, test hook, pty spawn (`ntpty.c`). |
| `app/NeXTerm.tiff` | The app icon. `tools/gen-icon.py` makes it. |
| `themes/` | The built-in themes (`Classic`, `Dusk`, `Graphite`, `Paper`, `TokyoNight`) in the theme file format. `themes/CREDITS.txt` names the source of Tokyo Night. |
| `docs/` | The screenshots of this README. The `-shot` screens of `docslook`, `themelook-paper`, `themelook-tokyonight`, `prefslook` and `iconlook`, cropped to the window frame. |
| `tools/nxlaunch.c` | Starts a GUI program in the desktop session of a user, from root. |
| `tools/ntrec.c` | Headless pty recorder. Makes the raw recordings for test fixtures. |
| `tools/guest-build.sh` | Copies the sources into a VM and builds them with guest `cc`. |
| `tools/install.sh` | Copies a built `NeXTerm.app` from a build VM into `/LocalApps` of a VM, with a backup. |
| `tools/guitest.sh` | Runs one GUI test (`test/gui/NAME.cmds`) of the app in a build VM and diffs its screen dumps. |
| `tools/secondinstance.sh` | Checks the AppKit 4.2 menu cell bug: no freed cell in the key equivalent table, and a second instance starts. |
| `tools/ownerpath.sh` | Runs the launch path of a real user in a build VM: the openstep-dotfiles dotfiles, an `open` launch, real keys, a raw-mode program, then `ls -l` and `top`, then Command-q. |
| `tools/audit.py` | The pre-publish audit of all history (`make audit`). It prints findings, never matched text. |
| `tools/gen-icon.py` | Draws the app icon and writes `app/NeXTerm.tiff`. It needs PIL (Homebrew `python3`). |
| `tools/seqtally.py` | Counts the control sequences in raw recordings. Prints no text from them. |
| `tools/scrub.py` | Makes a fixture from a raw recording: it replaces all text and keeps the sequences. |
| `tools/refcheck.py` | Plays each fixture in tmux and compares the text rows and the cursor with the core. |
| `tools/fuzzref.py` | Random streams through the core and tmux (a differential fuzz). |
| `tools/gen-width.py`, `tools/gen-nextstep.py`, `tools/gen-compose.py` | Make `core/ntwidth_tab.h`, `core/ntenc_tab.h` and `core/ntcompose_tab.h` from Unicode data. |
| `tools/gen-themes.py` | Makes `core/nttheme_tab.h` from `themes/*.plist`. `make themes-check` compares it with the committed header. |
| `test/rec/` | Recorder scripts for `ntrec`. |
| `test/probes/` | Probe programs: `keylog.m`, `fontenc.m`, `hello/` (Hello.app with `app.make`) (M1.0); `fgprobe.c` (foreground process group of a pty, M3.0); `winprobe.c` (the window size after the first slave open, M3.3). |
| `test/SEQUENCES.txt` | Sequence list for M1, from the recordings. |
| `test/KEYS.txt` | Key events in OPENSTEP through QEMU. |
| `test/FONTS.txt` | The measured fixed-pitch fonts and the font table (M4.0). |
| `test/PERF.txt` | The draw speed measurements (M5.1). |
| `test/run_tests.c` | Test runner: unit checks, then every fixture in `test/fixtures/MANIFEST`. |
| `test/fixtures/` | `NAME.vt` hand fixtures, `NAME.in` scrubbed recordings (`rec-*`), `NAME.dump` expected screens. |
| `test/REFGAPS.txt` | Known differences between the core and tmux, each with its reason. |
| `test/gui/` | GUI tests: `NAME.cmds` (test hook verbs), `NAME.keys` (real keys through QEMU), expected `*.dump`. |
| `test/bench/` | Draw speed tests (`drawbench`, `flood`), outside the GUI suite. |
| `test/soak/` | Memory tests (`churn`, `tabs8`, `soak`), outside the GUI suite. |
| `test/hookneg/` | Tests of the test hook that must end in `GUITEST-FAIL` (`raise`, `badtheme`). |
| `test/fixtures/local/` | Raw recordings. Git ignores this folder, because recordings can hold account data. |

### Build the tools

The tools build only with the guest compiler (gcc 2.7.2.1).

```
tools/guest-build.sh -vm VM -dir NAME tools     # tools/ntrec and tools/nxlaunch in /me/nexterm-NAME
tools/guest-build.sh -vm VM -dir NAME probes    # the probes in test/probes
tools/guest-build.sh -vm VM -dir NAME core      # the core runner with guest cc
```

### Test the app

Build the `tools` and `app` targets in a build VM first. Then run one test:

```
tools/guitest.sh -vm VM -dir NAME [-keys test/gui/NAME.keys] [-shot SHOT] [-timeout SECS] test/gui/NAME.cmds
```

The app reads the command file that `NEXTERM_TEST` names. `guitest.sh` starts the app with `nxlaunch`,
sends the real keys of the `-keys` file, and diffs every `dump` with `test/gui/<dump name>`.
The last line is `GUITEST-PASS` or `GUITEST-FAIL`. A wait that reaches its deadline fails the test.
GUI tests never use the user's VM.

Tests (M1): `smoke`, `colors`, `speed`, `resize`, `fullscreen` (vim, less, top), `keys`, `userresize`, `scroll`,
`look`, `pastekey`, `closehup`, `closeign`, `ctrly`, `tmux`, `htop`, `vimlook`.

Tests (M2): `scrollback`, `scrollback-real`, `evict`, `altpage`, `scrollwide`, `selview` (scrollback view);
`select`, `select-real`, `paste`, `services`, `drop`, `mouse`, `vim-mouse` (selection, Copy and Paste, Services, drag, mouse reports);
`find`, `find-real` (Find panel; `find-real` uses real keys: Command-f, then Return twice). A test with a `NAME.keys` file needs `-keys test/gui/NAME.keys`.

Tests (M3): `layout1`, `exitclose` (the layout dump, a shell exit); `tabs`, `tabclose`, `tabmark`, `tabresize`, `tabdraw`,
`tabkeys`, `windows`, `tablook` (tabs and windows); `split`, `splitresize`, `splitclose`, `splitdraw`, `splitmouse`,
`splitscroll`, `splitmin`, `splitnarrow`, `splitfocus`, `splitfocusout`, `splitkeys`, `splitdrag`, `splitlook` (split panes);
`confirm`, `confirmreal` (the close and quit confirm; `confirmreal` presses Return in the real panel), `nopty` (no free
pseudo-terminal), `splitrace` (two splits at once: each shell gets the size of its pane), `tabsplit` (splits in a hidden tab
through a window resize, a pane exit and a tab close), `tablabel` (the drawn tab bar shows the label of the active pane after
next-pane, prev-pane and a pane exit in a hidden tab), `m3look` (the look: three tabs, a 2x2 split).

Tests (M4): `colorprobe` (colour readback, M4.0); `prefsmodel`, `prefspersist1` then `prefspersist2` (run them in this order,
with nothing between them), `themes`, `colors0` (the profile store, the saved domain, user themes, today's colours and the
Info panel, M4.2); `prefspanel`, `prefswell`, `prefsbad`, `prefsync`, `prefskeys` (`-keys`), `prefsfield` (`-keys`: Return, Tab and a click in a field) (the Preferences panel, M4.4); `findclose` (`-keys`: Command-w closes the Find panel, M4.4);
`theme`, `themeall`, `fontsize`, `fontohlfs`, `cursorprof`, `cursordraw`, `cursortext`, `scrollprof`, `bellprof`,
`cmdprof`, `newsize`, `altmeta`, `splitprof`, `profdel`, `profrename`, `fitmin` (live apply of profile changes, M4.3);
`prefslive` (a theme from the Preferences panel applies to the open pane, M4.4); `rawthen` (the tty in raw mode
and back, then `ls -l` and `top`, under Paper, M4.4).

Tests (M5): `theme-tokyo` (the Tokyo Night colours, M5.6); `iconlook` (the Info panel with the app icon, M5.3);
`docslook` (the screen of `docs/tabs-splits.png`, M5.4).

These tests end without `quit`, so run them with `-shot NAME`: `tablook`, `splitlook`, `m3look`, `prefslook`,
`themelook-classic`, `themelook-paper`, `themelook-graphite`, `themelook-dusk`, `themelook-tokyonight`, `fontlook-small`,
`fontlook-large`, `fontlook-ohlfs`, `fontlook-ohlfs12`, `fontlook-ohlfs16`, `iconlook` and `docslook`.

Tests outside the suite (`test/gui/*.cmds` does not include them):

- `test/bench/drawbench.cmds` and `test/bench/flood.cmds` (`-timeout 600`): the draw speed (`test/PERF.txt`).
  The `bench-draw` verb fails when the median time of a frame is over its limit.
- `test/soak/churn.cmds` and `test/soak/tabs8.cmds` (`-timeout 900`), and `test/soak/soak.cmds` (`-timeout 2700`, 30 minutes):
  the memory checks of the "Memory" section.
- `test/hookneg/raise.cmds` and `test/hookneg/badtheme.cmds` (`-timeout 60`): each must end in `GUITEST-FAIL`.
  `raise` fails with "exception" (the hook catches an exception in a verb). `badtheme` fails with "no theme"
  (`profile-set` of a theme name that no theme has).

Profile dumps: `dump-profiles` (`*.profiles`), `dump-themes` (`*.themes`), `dump-colors` (`*.colors`), `dump-prefs` (`*.prefs`).
`dump-view` files (`*.view`) hold the rows that the view shows and a `sel` line when a selection exists.
GUI tests use the `NeXTermTest` pasteboard, never the general pasteboard.
`tmux` and `htop` need the openstep-pkg packages libevent, tmux 2.9a and htop 2.2.0 in the VM.

Two tools run real input without the test hook:

```
tools/secondinstance.sh -vm VM -dir NAME [-panel]
tools/ownerpath.sh -vm VM -dir NAME [-control]
```

- `secondinstance.sh`: step 1 checks under gdb that no freed menu cell stays in the AppKit key equivalent table.
  Step 2 starts a second instance next to a first one; it must run 25 s with no new FREED line.
  With `-panel`, a click and Command-, open the Preferences panel in the first instance before the second one starts.
  The last line is `SECONDINSTANCE-PASS` or `SECONDINSTANCE-FAIL`.
- `ownerpath.sh`: install the app into the VM first (`install.sh -to VM`). The tool puts the openstep-dotfiles
  dotfiles in `/me` (the old ones come back at the end) and launches `/LocalApps/NeXTerm.app` with `open`.
  With real keys, it runs a raw-mode program, then `ls -l /` and `top`, then Command-q with the confirm.
  The raw-mode program is the openstep-claude `xtest/rawmode-entry.js` bundle in nxnode; see the script header.
  The tty modes after the program must be the modes before it. `-control` leaves the tty raw (`stty raw -echo`);
  that run must end in `OWNERPATH-FAIL`. The last line is `OWNERPATH-PASS` or `OWNERPATH-FAIL`.
  The tool never runs `claude`.

### Test the core

Run these commands in the repository root on the Mac.

```
make test                 # c89 -pedantic -Werror build, libc symbol check, runner, ASan+UBSan runner
make refcheck             # every fixture against tmux (needs tmux 3.x)
make obj/libnt.dylib && tools/fuzzref.py -n 400 -s 1     # differential fuzz against tmux
tools/guest-build.sh -vm VM -dir NAME core               # the same runner with guest cc
```

The runner prints one `FAIL` line for each failure, then `PASS n FAIL m`.
The Mac and the guest run the same checks, so the counts must be the same.
`obj/run_tests -d NAME` prints the core dump of one fixture. `obj/run_tests -p` measures speed.
The libc symbol check needs the guest's `sys.nm` (`SYSNM=PATH`, default `../openstep-xtools/sysroot/sys.nm`).
Without the file, it prints `symcheck: SKIP`.

Fixture rules:

- A hand fixture (`NAME.vt`) holds text with C escapes and `%size`, `%resize` and `%reply` lines.
  Write its `NAME.dump` from the expected screen, then run `make refcheck` on it.
- A recorded fixture comes from `tools/scrub.py`. Never commit a raw recording.
- Write a new `NAME.dump` with `obj/run_tests -f test/fixtures -u NAME` only after `make refcheck` agrees.
- When a fixture differs from tmux on purpose, add the reason to `test/REFGAPS.txt`.

### Record a program

```
ntrec -a -u me -s 80x24 -i test/rec/vim.rec -o vim.raw /usr/local/bin/vim edit.c
```

`ntrec` writes `vim.raw` (all output bytes), `vim.raw.log` (events and answered queries) and `vim.raw.timing`.
Run `claude` only in the user's VM. A build VM can hold a copy of the Claude login, and a token refresh there can log the user's VM out.

### Audit before a push

```
make audit AUDIT_EXTRA=FILE [SYSNM=PATH]
```

`tools/audit.py` reads every object of every ref, every commit message and every author. It looks for secrets,
e-mail addresses, private paths, the patterns of FILE (one regex per line; keep FILE outside the repository),
images and other binary files, large files, NeXT headers, recordings that are not scrubbed, and files made from
Claude Code. It prints the check, the path and the commit, and never the matched text. The images at
`app/NeXTerm.tiff` and `docs/*.png` print `REVIEW`: look at each one before a push.
`tools/audit-known.txt` lists the findings in old commits that a person checked.

## Third-party data

- The width, composition and encoding tables in `core/` come from Unicode data files. Unicode license:
  https://www.unicode.org/license.txt
- `core/ntenc_tab.h` comes from `NEXTSTEP.TXT` of the Unicode Consortium. Its notice is in the file.
- The Tokyo Night theme: colours from Tokyo Night by Folke Lemaitre (github.com/folke/tokyonight.nvim), Apache-2.0.
  `themes/CREDITS.txt` names the file and the commit.

## License

MIT. See `LICENSE`.

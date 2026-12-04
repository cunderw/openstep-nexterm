# openstep-nexterm

NeXTerm.app is a terminal emulator for OPENSTEP 4.2 (Intel). It emulates a subset of xterm-256color.
This repository is at milestone M1: one window runs bash, vim, less, top, nano, tmux and htop. The owner checks Claude Code by hand; no gate checks it.

## Layout

| Path | Contents |
|---|---|
| `core/` | C89 terminal core: parser, screen, scrollback, keys, replies, dump. The API is `core/nt.h`. |
| `app/` | Objective-C front end (`NeXTerm.app`): session, view, glyphs, window, test hook, pty spawn (`ntpty.c`). |
| `tools/nxlaunch.c` | Starts a GUI program in the desktop session of a user, from root. |
| `tools/ntrec.c` | Headless pty recorder. Makes the raw recordings for test fixtures. |
| `tools/guest-build.sh` | Copies the sources into a VM and builds them with guest `cc`. |
| `tools/guitest.sh` | Runs one GUI test (`test/gui/NAME.cmds`) of the app in a build VM and diffs its screen dumps. |
| `tools/install.sh` | Copies a built `NeXTerm.app` from a build VM into `/LocalApps` of a VM, with a backup. |
| `tools/seqtally.py` | Counts the control sequences in raw recordings. Prints no text from them. |
| `tools/scrub.py` | Makes a fixture from a raw recording: it replaces all text and keeps the sequences. |
| `tools/refcheck.py` | Plays each fixture in tmux and compares the text rows and the cursor with the core. |
| `tools/fuzzref.py` | Random streams through the core and tmux (a differential fuzz). |
| `tools/gen-width.py`, `tools/gen-nextstep.py` | Make `core/ntwidth_tab.h` and `core/ntenc_tab.h` from Unicode data. |
| `test/rec/` | Recorder scripts for `ntrec`. |
| `test/probes/` | M1.0 probe programs: `keylog.m`, `fontenc.m`, `hello/` (Hello.app with `app.make`). |
| `test/SEQUENCES.txt` | Sequence list for M1, from the recordings. |
| `test/KEYS.txt` | Key events in OPENSTEP through QEMU. |
| `test/run_tests.c` | Test runner: unit checks, then every fixture in `test/fixtures/MANIFEST`. |
| `test/fixtures/` | `NAME.vt` hand fixtures, `NAME.in` scrubbed recordings (`rec-*`), `NAME.dump` expected screens. |
| `test/REFGAPS.txt` | Known differences between the core and tmux, each with its reason. |
| `test/gui/` | GUI tests: `NAME.cmds` (test hook verbs), `NAME.keys` (real keys through QEMU), expected `*.dump`. |
| `test/fixtures/local/` | Raw recordings. Git ignores this folder, because recordings can hold account data. |

## Build the tools

The tools build only with the guest compiler (gcc 2.7.2.1).
`tools/guest-build.sh` needs an `openstep-qemu-env` checkout. Set `NEXTERM_QEMU_ENV` if it is not next to this repository.

```
tools/guest-build.sh -vm VM -dir NAME tools     # tools/ntrec and tools/nxlaunch in /me/nexterm-NAME
tools/guest-build.sh -vm VM -dir NAME probes    # M1.0 probes
```

Without `-vm`, the script uses the user's VM.

## Build and install the app

```
tools/guest-build.sh -vm VM -dir NAME app       # app/NeXTerm.app (gnumake, app.make) against core/
tools/install.sh -from VM -dir NAME             # into /LocalApps of the user's VM; old copy to /private/nexterm-backup
```

The `app` target prints each warning line of `app/build.log`. A clean build prints none.
Each `app` build starts from no objects, because `app.make` does not rebuild objects after a header change.

## Test the app

Build the `tools` and `app` targets in a build VM first. Then run one test:

```
tools/guitest.sh -vm VM -dir NAME [-keys test/gui/NAME.keys] [-shot SHOT] test/gui/NAME.cmds
```

The app reads the command file that `NEXTERM_TEST` names. `guitest.sh` starts the app with `nxlaunch`,
sends the real keys of the `-keys` file, and diffs every `dump` with `test/gui/<dump name>`.
The last line is `GUITEST-PASS` or `GUITEST-FAIL`. A wait that reaches its deadline fails the test.

Tests: `smoke`, `colors`, `speed`, `resize`, `fullscreen` (vim, less, top), `keys`, `userresize`, `scroll`,
`look`, `pastekey`, `closehup`, `closeign`, `ctrly`, `tmux`, `htop`, `vimlook`.
`tmux` and `htop` need the openstep-pkg packages libevent, tmux 2.9a and htop 2.2.0 in the VM.

Speed (M1.4, build VM, `speed` test): `cat` of a 202,800-byte file ends 159 ms after the command.
`speed.stats`: 164 reads, 10 frames, draw time 7.5 ms in all (client side), 1.5 ms at most for one frame.
The `bytes` counter (205,849) is larger than the file. It counts all data the app read in the session, with CRLF, prompts and echo.

## Test the core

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

Fixture rules:

- A hand fixture (`NAME.vt`) holds text with C escapes and `%size`, `%resize` and `%reply` lines.
  Write its `NAME.dump` from the expected screen, then run `make refcheck` on it.
- A recorded fixture comes from `tools/scrub.py`. Never commit a raw recording.
- Write a new `NAME.dump` with `obj/run_tests -f test/fixtures -u NAME` only after `make refcheck` agrees.
- When a fixture differs from tmux on purpose, add the reason to `test/REFGAPS.txt`.

## Record a program

```
ntrec -a -u me -s 80x24 -i test/rec/vim.rec -o vim.raw /usr/local/bin/vim edit.c
```

`ntrec` writes `vim.raw` (all output bytes), `vim.raw.log` (events and answered queries) and `vim.raw.timing`.
Run `claude` only in the user's VM. A build VM can hold a copy of the Claude login, and a token refresh there can log the user's VM out.

## License

MIT. See `LICENSE`.

# openstep-nexterm

NeXTerm.app is a terminal emulator for OPENSTEP 4.2 (Intel). It emulates a subset of xterm-256color.
This repository is at milestone M1.0 (probes). The app does not exist yet.

## Layout

| Path | Contents |
|---|---|
| `core/` | C89 terminal core (parser, screen, scrollback). Starts in M1.2. |
| `app/` | Objective-C front end. Now only `ntpty.c` and `ntpty.h` (pty spawn and resize). |
| `tools/nxlaunch.c` | Starts a GUI program in the desktop session of a user, from root. |
| `tools/ntrec.c` | Headless pty recorder. Makes the raw recordings for test fixtures. |
| `tools/guest-build.sh` | Copies the sources into a VM and builds them with guest `cc`. |
| `tools/seqtally.py` | Counts the control sequences in raw recordings. Prints no text from them. |
| `test/rec/` | Recorder scripts for `ntrec`. |
| `test/probes/` | M1.0 probe programs: `keylog.m`, `fontenc.m`, `hello/` (Hello.app with `app.make`). |
| `test/SEQUENCES.txt` | Sequence list for M1, from the recordings. |
| `test/KEYS.txt` | Key events in OPENSTEP through QEMU. |
| `test/fixtures/local/` | Raw recordings. Git ignores this folder, because recordings can hold account data. |

## Build the tools

The tools build only with the guest compiler (gcc 2.7.2.1).
`tools/guest-build.sh` needs an `openstep-qemu-env` checkout. Set `NEXTERM_QEMU_ENV` if it is not next to this repository.

```
tools/guest-build.sh -vm VM -dir NAME tools     # tools/ntrec and tools/nxlaunch in /me/nexterm-NAME
tools/guest-build.sh -vm VM -dir NAME probes    # M1.0 probes
```

Without `-vm`, the script uses the user's VM.

## Record a program

```
ntrec -a -u me -s 80x24 -i test/rec/vim.rec -o vim.raw /usr/local/bin/vim edit.c
```

`ntrec` writes `vim.raw` (all output bytes), `vim.raw.log` (events and answered queries) and `vim.raw.timing`.
Run `claude` only in the user's VM. A build VM can hold a copy of the Claude login, and a token refresh there can log the user's VM out.

## License

MIT. See `LICENSE`.

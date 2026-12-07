#!/bin/bash
# ownerpath.sh: the launch path of a real user in a build VM, with real input and no test hook.
#
# Usage: tools/ownerpath.sh -vm VM [-dir NAME] [-dotfiles DIR] [-out DIR] [-control]
#   -vm VM         build VM (never the user's VM)
#   -dir NAME      guest directory /me/nexterm-NAME with tools/nxlaunch and app/NeXTerm.app
#                  (default: the base name of this repo or worktree)
#   -dotfiles DIR  openstep-dotfiles checkout (default: ../openstep-dotfiles next to the repo,
#                  else next to the openstep-qemu-env checkout)
#   -out DIR       local folder for logs and screenshots (default test/gui/out/ownerpath)
#   -control       the raw-mode step runs "stty raw -echo" and gives no restore.
#                  This run MUST end in OWNERPATH-FAIL: it proves that the stty check sees
#                  a tty that a program leaves in raw mode.
#
# The app is /LocalApps/NeXTerm.app of the VM: install it first with
#   tools/install.sh -from VM -dir NAME -to VM
# Its build stamp (Resources/BUILD, from guest-build.sh) must name the commit of this checkout,
# with no "dirty" mark.
# The raw-mode step needs an nxnode with the tty restore (openstep-claude f8c3fad or later) at
# /usr/local/lib/claude/nxnode, and the bundle of openstep-claude xtest/rawmode-entry.js at
# /tmp/nt-rawmode.mjs. Bundle it on the Mac in openstep-claude:
#   NX_ENTRY=xtest/rawmode-entry.js NX_OUT=/tmp/rawmode.mjs node bin/bundle.mjs
# This script never runs claude.
#
# Steps:
#   1. Save /me/.bashrc, /me/.bash_profile and /me/.inputrc in /me/.ownerpath-save, and put
#      the openstep-dotfiles copies there. The size of each copy in the guest must be the size
#      of its source, else the run stops. The saved files come back at the end.
#   2. Launch the app as the Workspace does: nxlaunch /usr/bin/open /LocalApps/NeXTerm.app.
#   3. Click into the window (QEMU pointer, openstep-qemu-env tools/mouse.py) and type with
#      real keys (vm.py): stty before, the raw-mode program, stty after, ls -l /, top, q.
#   4. Command-q while top runs: the confirm panel must hold the app; Return quits it.
# Checks: the tty modes after the raw-mode program are the modes before it; the raw-mode
# program ends with status 0; top runs and the shell takes a command after it; the confirm
# holds the app and Return quits it; no new FREED or objc line in /usr/adm/messages.
# Every wait has a deadline, and a deadline is a failure.
# The screenshots (OUT/op-*.png) are for a person to view: ls -l must show no staircase.
# The last line is OWNERPATH-PASS or OWNERPATH-FAIL; the exit status follows it.
#
# It needs the screen layout of the build VMs: 1600x1200, the first window at 80,60.
# NEXTERM_QEMU_ENV names the openstep-qemu-env checkout (default: ../openstep-qemu-env next to the repo).
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
VM=; NAME=$(basename "$REPO"); OUT=; DF=; CONTROL=
usage() { echo "usage: $0 -vm VM [-dir NAME] [-dotfiles DIR] [-out DIR] [-control]" >&2; exit 64; }
while [ $# -gt 0 ]; do
  case "$1" in
    -vm|-dir|-dotfiles|-out) [ $# -ge 2 ] || { echo "ownerpath: $1 needs a value" >&2; usage; }
       case "$1" in -vm) VM=$2;; -dir) NAME=$2;; -dotfiles) DF=$2;; -out) OUT=$2;; esac; shift 2;;
    -control) CONTROL=1; shift;;
    *) usage;;
  esac
done
[ -n "$VM" ] || { echo "ownerpath: -vm VM is required" >&2; usage; }
[ "$VM" != user ] || { echo "ownerpath: -vm must name a build VM, not the user's VM" >&2; exit 64; }
case "$NAME" in *[!A-Za-z0-9._-]*|"") echo "ownerpath: bad -dir '$NAME'" >&2; exit 64;; esac
Q=${NEXTERM_QEMU_ENV:-$REPO/../openstep-qemu-env}
if [ -z "$DF" ]; then
  DF=$REPO/../openstep-dotfiles
  [ -f "$DF/.bashrc" ] || DF=$Q/../openstep-dotfiles
fi
[ -x "$Q/guest" ] || { echo "ownerpath: no openstep-qemu-env at $Q (set NEXTERM_QEMU_ENV)" >&2; exit 64; }
[ -S "$Q/vms/$VM/qmp.sock" ] || { echo "ownerpath: no $Q/vms/$VM/qmp.sock (is $VM running?)" >&2; exit 64; }
for f in .bashrc .bash_profile .inputrc; do
  [ -f "$DF/$f" ] || { echo "ownerpath: no $DF/$f (set -dotfiles)" >&2; exit 64; }
done
OUT=${OUT:-$REPO/test/gui/out/ownerpath}
mkdir -p "$OUT"; rm -f "$OUT"/*
GD=/me/nexterm-$NAME
NXL=$GD/tools/nxlaunch
APP=/LocalApps/NeXTerm.app
NXNODE=/usr/local/lib/claude/nxnode
MJS=/tmp/nt-rawmode.mjs
FAILS=0

wait1() { perl -e "select(undef,undef,undef,$1)"; }
g() {
  local i out
  for i in 1 2 3 4 5 6 7 8; do
    out=$(cd "$Q" && ./guest -vm "$VM" "$@" 2>&1)
    case "$out" in *ConnectionRefused*|*"synchronization failed"*) wait1 15;; *) echo "$out"; return;; esac
  done
  echo "$out"
}
fail() { echo "ownerpath: FAIL $*"; FAILS=$((FAILS + 1)); }
die() { echo "ownerpath: $*"; echo "OWNERPATH-FAIL"; exit 1; }
vm() { python3 "$Q/vm.py" -vm "$VM" "$@" > /dev/null 2>&1; }
type1() { vm type "$1"; wait1 "$2"; }
shot() { VMSHOTS=$OUT python3 "$Q/vm.py" -vm "$VM" shot "$1" > /dev/null 2>&1; }
syslog_count() { g 'egrep -c "FREED|objc" /usr/adm/messages' | tr -dc '0-9'; }
running() { g "ps -axc | egrep ' NeXTerm\$' > /dev/null && echo APP-RUNNING" | grep -c APP-RUNNING; }
# waitfile PATH SECS: wait until the guest file PATH exists.
waitfile() {
  local i
  for i in $(seq 1 "$2"); do
    case "$(g "[ -f $1 ] && echo HAVE")" in *HAVE*) return 0;; esac
    wait1 1
  done
  return 1
}
# dump FILE: a PPM screen dump through the QEMU monitor; fails when it is not complete in 5 s.
dump() {
  local i
  rm -f "$1"
  python3 "$Q/vm.py" -vm "$VM" raw "screendump $1" > /dev/null 2>&1
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ "$(wc -c < "$1" 2>/dev/null | tr -d ' ')" = 5760017 ] && return 0
    wait1 0.5
  done
  return 1
}
# window_shown FILE: the first window is key at 80,60: its title bar row (y 71) is dark.
window_shown() {
  /usr/bin/python3 -I -c '
import sys
d = open(sys.argv[1], "rb").read()
parts = d.split(b"\n", 3)
w = int(parts[1].split()[0]); px = parts[3]
n = sum(1 for x in range(100, 701) if sum(px[(71 * w + x) * 3:(71 * w + x) * 3 + 3]) < 200)
sys.exit(0 if n >= 0.6 * 601 else 1)' "$1"
}

if [ -n "$CONTROL" ]; then MODE="control run (stty raw -echo, no restore)"; else MODE="raw mode through $NXNODE $MJS"; fi
echo "ownerpath: $VM, $GD, $MODE"
pre=$(g "[ -x $NXL ] && echo HAVE-NXL; [ -x $APP/NeXTerm ] && echo HAVE-APP; [ -x $NXNODE ] && echo HAVE-NXNODE; [ -f $MJS ] && echo HAVE-MJS; \
echo stamp-installed: \`cat $APP/Resources/BUILD 2>&1\`; \
ps -axc | egrep ' NeXTerm\$' > /dev/null && echo APP-RUNNING")
echo "$pre" > "$OUT/precheck.txt"
echo "$pre" | grep stamp-
case "$pre" in *HAVE-NXL*) ;; *) die "no $NXL in $VM (guest-build.sh -vm $VM -dir $NAME tools)";; esac
case "$pre" in *HAVE-APP*) ;; *) die "no $APP in $VM (install.sh -from VM -dir $NAME -to $VM)";; esac
case "$pre" in *APP-RUNNING*) die "NeXTerm already runs in $VM; quit it first";; esac
if [ -z "$CONTROL" ]; then
  case "$pre" in *HAVE-NXNODE*) ;; *) die "no $NXNODE in $VM";; esac
  case "$pre" in *HAVE-MJS*) ;; *) die "no $MJS in $VM (the rawmode-entry.js bundle)";; esac
fi
si=$(echo "$pre" | sed -n 's/^stamp-installed: //p')
head=$(git -C "$REPO" rev-parse HEAD 2>/dev/null)
echo "ownerpath: this checkout is at $head"
[ -n "$head" ] && [ "$si" = "$head" ] || die "the stamp of $APP is not this commit with a clean tree (\"$si\"; commit, build and install first)"

# ---- step 1: the owner's dotfiles; the old ones come back at the end
restore() {
  if [ "$(running)" = 1 ]; then g "for p in \`ps -axc | egrep ' NeXTerm\$' | awk '{print \$1}'\`; do kill \$p; done" > /dev/null; fi
  g "cd /me && for f in .bashrc .bash_profile .inputrc; do rm -f \$f; if [ -f .ownerpath-save/\$f ]; then mv .ownerpath-save/\$f \$f; fi; done; rmdir .ownerpath-save 2>/dev/null; ls -l /me/.bashrc /me/.bash_profile /me/.inputrc 2>&1" > "$OUT/dotfiles-restore.txt"
}
g "ls -l /me/.bashrc /me/.bash_profile /me/.inputrc 2>&1" > "$OUT/dotfiles-before.txt"
out=$(g "cd /me && if [ -d .ownerpath-save ]; then echo SAVE-EXISTS; else mkdir .ownerpath-save && for f in .bashrc .bash_profile .inputrc; do if [ -f \$f ]; then cp -p \$f .ownerpath-save/\$f; fi; done && echo SAVED; fi")
case "$out" in *SAVED*) ;; *SAVE-EXISTS*) die "/me/.ownerpath-save exists in $VM (an earlier run did not end); restore it by hand";; *) echo "$out"; die "cannot save the dotfiles";; esac
trap restore EXIT
# put FILE: copy DF/FILE to /me/FILE (up to 3 tries) until the guest file has the size of the source.
put() {
  local i want have
  want=$(wc -c < "$DF/$1" | tr -d ' ')
  for i in 1 2 3; do
    (cd "$Q" && ./guest -vm "$VM" put "$DF/$1" "/me/$1") > /dev/null 2>&1
    have=$(g "if [ -f /me/$1 ]; then wc -c < /me/$1; else echo none; fi" | tr -d ' ')
    [ "$have" = "$want" ] && return 0
    wait1 5
  done
  echo "ownerpath: /me/$1 has size $have in $VM, the source has $want"
  return 1
}
for f in .bashrc .bash_profile .inputrc; do put $f || die "the dotfile $f is not in /me"; done
g "chown me /me/.bashrc /me/.bash_profile /me/.inputrc; chmod 644 /me/.bashrc /me/.bash_profile /me/.inputrc; rm -f /tmp/op-*; ls -l /me/.bashrc /me/.bash_profile /me/.inputrc" > "$OUT/dotfiles.txt"

# ---- step 2: launch with open, as the Workspace does
S0=$(syslog_count)
g "$NXL /usr/bin/open $APP; echo launched" > "$OUT/launch.txt"
seen=
for i in $(seq 1 40); do
  if dump "$OUT/watch.ppm" && window_shown "$OUT/watch.ppm"; then seen=$i; break; fi
  wait1 1
done
rm -f "$OUT/watch.ppm"
[ -n "$seen" ] || { shot op-nowindow; die "no key window at 80,60 within 40 s (see $OUT/op-nowindow.png)"; }
g "ps -axuww | egrep '[N]eXTerm.app'" > "$OUT/ps-launch.txt"
grep -q NeXTerm "$OUT/ps-launch.txt" || die "no NeXTerm process after the launch"
wait1 3
shot op-1-launched

# ---- step 3: real input
python3 "$Q/tools/mouse.py" "$VM" c:410,268 > /dev/null 2>&1; wait1 2
type1 'echo op-""start > /tmp/op-start.txt\n' 2
waitfile /tmp/op-start.txt 10 || die "the shell did not take the typed command (no /tmp/op-start.txt)"
type1 'stty everything 2> /tmp/op-stty-before.txt\n' 2
if [ -n "$CONTROL" ]; then
  type1 'stty raw -echo; echo rc=0 > /tmp/op-rc.txt\n' 3
else
  type1 "$NXNODE $MJS; echo rc=\$? > /tmp/op-rc.txt\\n" 3
fi
waitfile /tmp/op-rc.txt 30 || fail "the raw-mode step did not end within 30 s"
type1 'stty everything 2> /tmp/op-stty-after.txt\n' 2
type1 'clear; ls -l /\n' 4
shot op-2-ls
type1 'top\n' 6
shot op-3-top
g "ps -axc | egrep ' top\$'" > "$OUT/ps-top.txt"
grep -q top "$OUT/ps-top.txt" || fail "top does not run"
type1 'q' 3
type1 'clear; echo after-""top-ok > /tmp/op-after.txt; ls /\n' 3
shot op-4-after
waitfile /tmp/op-after.txt 10 || fail "the shell did not take a command after top"

# ---- step 4: Command-q while top runs: the confirm holds the app, Return quits
type1 'top\n' 5
vm key alt-q; wait1 4
shot op-5-confirm
[ "$(running)" = 1 ] || fail "Command-q quit the app with top running (no confirm)"
vm key ret
gone=
for i in $(seq 1 20); do
  [ "$(running)" = 0 ] && { gone=1; break; }
  wait1 1
done
[ -n "$gone" ] || fail "the app runs 20 s after Return in the confirm"
S1=$(syslog_count)

# ---- checks
g "echo ==rc; cat /tmp/op-rc.txt; echo ==before; cat /tmp/op-stty-before.txt; echo ==after; cat /tmp/op-stty-after.txt; \
if cmp -s /tmp/op-stty-before.txt /tmp/op-stty-after.txt && [ -s /tmp/op-stty-before.txt ]; then echo STTY-SAME; else echo STTY-DIFFERENT; fi" > "$OUT/stty.txt"
cat "$OUT/stty.txt"
grep -q '^rc=0$' "$OUT/stty.txt" || fail "the raw-mode program did not end with status 0"
grep -q STTY-SAME "$OUT/stty.txt" || fail "the tty modes after the raw-mode step are not the modes before it"
if [ -n "$S0" ] && [ -n "$S1" ]; then
  [ "$S0" = "$S1" ] || fail "the runtime logged a FREED/objc line ($S0 before, $S1 after)"
  echo "ownerpath: FREED/objc lines: $S0 before, $S1 after"
else
  fail "cannot count FREED/objc lines in /usr/adm/messages"
fi
echo "ownerpath: screenshots in $OUT (op-*.png)"
if [ "$FAILS" = 0 ]; then echo "OWNERPATH-PASS"; exit 0; fi
echo "OWNERPATH-FAIL ($FAILS failures, logs in $OUT)"; exit 1

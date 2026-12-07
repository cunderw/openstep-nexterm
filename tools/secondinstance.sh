#!/bin/bash
# secondinstance.sh: a second NeXTerm must start while a first one runs.
#
# Usage: tools/secondinstance.sh -vm VM [-dir NAME] [-out DIR] [-panel]
#   -vm VM     build VM (never the user's VM)
#   -dir NAME  guest directory /me/nexterm-NAME with tools/nxlaunch and app/NeXTerm.app
#   -out DIR   local folder for logs (default test/gui/out/secondinstance)
#   -panel     in step 2, open the Preferences panel in the first instance with real input
#              (a click in its window, then Command-,) before the second instance starts.
#              The panel builds more menu and control cells. The check reads two QEMU screen
#              dumps (PPM, no third-party Python module): the panel frame must be absent
#              before Command-, and present after it. The screenshot is OUT/panel.png.
#              It needs the screen layout of the build VMs (1600x1200, the first window at
#              80,60 and the panel at 533,140).
#
# Cause (AppKit 4.2): each new NSMenu makes a prototype NSMenuCell and releases it.
# -[NSMenuCell dealloc] removes the cell from the key equivalent table, and then
# -[NSButtonCell dealloc] calls setKeyEquivalent:@"". When no live cell holds "",
# the dying cell enters the table again. The table keeps a pointer to a freed cell.
# A later prototype cell at the same address finds itself in the table on dealloc,
# and the table releases it a second time: "FREED(id): message _setControlView:".
# The address reuse depends on the heap layout, so the crash shows only in some launches.
#
# Step 1 (layout-free): run the app under the guest gdb to -[NTWindowController init...],
#   trace each NSMenuCell init and dealloc, and read [NSMenuCell _cellForKeyEquiv:@""].
#   The entry must be 0 or a cell with no dealloc after its last init.
# Step 2: launch one app, then a second; the second must live 25 s and the runtime must
#   log no new FREED or objc line.
# Every wait has a deadline, and a deadline is a failure.
# The last line is SECONDINSTANCE-PASS or SECONDINSTANCE-FAIL.
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
VM=; NAME=$(basename "$REPO"); OUT=; PANEL=
while [ $# -gt 0 ]; do
  case "$1" in
    -vm|-dir|-out) [ $# -ge 2 ] || { echo "usage: $0 -vm VM [-dir NAME] [-out DIR] [-panel]" >&2; echo "secondinstance: $1 needs a value" >&2; exit 64; }
       case "$1" in -vm) VM=$2;; -dir) NAME=$2;; -out) OUT=$2;; esac; shift 2;;
    -panel) PANEL=1; shift;;
    *) echo "usage: $0 -vm VM [-dir NAME] [-out DIR] [-panel]" >&2; exit 64;;
  esac
done
[ -n "$VM" ] || { echo "secondinstance: -vm VM is required" >&2; exit 64; }
[ "$VM" != user ] || { echo "secondinstance: -vm must name a build VM, not the user's VM" >&2; exit 64; }
Q=${NEXTERM_QEMU_ENV:-$REPO/../openstep-qemu-env}
[ -x "$Q/guest" ] || { echo "secondinstance: no openstep-qemu-env at $Q (set NEXTERM_QEMU_ENV)" >&2; exit 64; }
OUT=${OUT:-$REPO/test/gui/out/secondinstance}
mkdir -p "$OUT"; rm -f "$OUT"/*
GD=/me/nexterm-$NAME
T=$GD/gui-secondinstance
APP=$GD/app/NeXTerm.app
NXL=$GD/tools/nxlaunch
FAILS=0

wait1() { perl -e "select(undef,undef,undef,$1)"; }
g() {
  local i out
  for i in 1 2 3 4 5 6 7 8; do
    out=$(cd "$Q" && GUEST_TIMEOUT=600 ./guest -vm "$VM" "$@" 2>&1)
    case "$out" in *ConnectionRefused*|*"synchronization failed"*) wait1 15;; *) echo "$out"; return;; esac
  done
  echo "$out"
}
fail() { echo "secondinstance: FAIL $*"; FAILS=$((FAILS + 1)); }
syslog_count() { g 'egrep -c "FREED|objc" /usr/adm/messages' | tr -dc '0-9'; }

# Screen checks for -panel. The QEMU monitor socket is free while the agent socket is busy.
# dump FILE: a PPM screen dump; fails when the file is not complete within 5 s.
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
# dark FILE X0 Y0 X1 Y1 MIN: at least the fraction MIN of the pixels of the line from X0,Y0
# to X1,Y1 (a row or a column, inclusive) is dark (R+G+B < 200).
dark() {
  /usr/bin/python3 -I -c '
import sys
f, x0, y0, x1, y1, mn = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5]), float(sys.argv[6])
d = open(f, "rb").read()
parts = d.split(b"\n", 3)
if parts[0] != b"P6": sys.exit(2)
w, h = map(int, parts[1].split()); px = parts[3]
pts = [(x, y0) for x in range(x0, x1 + 1)] if y0 == y1 else [(x0, y) for y in range(y0, y1 + 1)]
n = sum(1 for x, y in pts if sum(px[(y * w + x) * 3:(y * w + x) * 3 + 3]) < 200)
sys.exit(0 if n >= mn * len(pts) else 1)' "$@"
}
# The Preferences panel frame: its right edge and its bottom edge are black lines.
panel_shown() { dark "$1" 1066 150 1066 650 0.9 && dark "$1" 540 659 1060 659 0.9; }
# The first window is key: its title bar row (y 71) is dark.
window_shown() { dark "$1" 100 71 700 71 0.6; }
# panel_watch runs in the background during step 2. The second instance starts 20 s after the
# first one, so Command-, must go out within 17 s of the start (wall time, $SECONDS). It waits
# for the first window, clicks into it, sends Command-, and checks the panel.
panel_watch() {
  local t0=$SECONDS seen=
  while [ $((SECONDS - t0)) -lt 13 ]; do
    if dump "$OUT/watch.ppm" && window_shown "$OUT/watch.ppm"; then seen=$((SECONDS - t0)); break; fi
    wait1 1
  done
  [ -n "$seen" ] || { echo "PANEL-FAIL: the first window did not show within 13 s" > "$OUT/panel.txt"; return; }
  if panel_shown "$OUT/watch.ppm"; then echo "PANEL-FAIL: the panel check matches before Command-," > "$OUT/panel.txt"; return; fi
  wait1 2
  python3 "$Q/tools/mouse.py" "$VM" c:410,268 > /dev/null 2>&1
  wait1 1
  if [ $((SECONDS - t0)) -gt 17 ]; then
    echo "PANEL-FAIL: Command-, would go out $((SECONDS - t0)) s after the start, after 17 s" > "$OUT/panel.txt"; return
  fi
  sent=$((SECONDS - t0))
  python3 "$Q/vm.py" -vm "$VM" key alt-comma > /dev/null 2>&1
  wait1 3
  VMSHOTS=$OUT python3 "$Q/vm.py" -vm "$VM" shot panel > /dev/null 2>&1
  dump "$OUT/after.ppm" || { echo "PANEL-FAIL: no screen dump after Command-," > "$OUT/panel.txt"; return; }
  if panel_shown "$OUT/after.ppm"; then echo "PANEL-OPEN (window at ${seen} s, Command-, at ${sent} s)" > "$OUT/panel.txt"
  else echo "PANEL-FAIL: no Preferences panel after Command-, (see $OUT/panel.png)" > "$OUT/panel.txt"; fi
}

g "if [ ! -d $T ]; then mkdir $T; fi; chmod 777 $T; rm -f $T/*; [ -x $APP/NeXTerm ] && [ -x $NXL ] && [ -x /bin/gdb ] && echo HAVE-ALL" > "$OUT/precheck.txt"
grep -q HAVE-ALL "$OUT/precheck.txt" || { cat "$OUT/precheck.txt"; echo "SECONDINSTANCE-FAIL: app, nxlaunch or /bin/gdb missing in $VM:$GD"; exit 1; }

# ---- step 1: the key equivalent table after the menu is built (no other NeXTerm runs)
cat > "$OUT/gdb.cmd" <<'EOF'
break main
run
break -[NSMenuCell init]
commands
silent
printf "init %x\n", *(int*)($ebp+8)
continue
end
break -[NSMenuCell dealloc]
commands
silent
printf "dealloc %x\n", *(int*)($ebp+8)
continue
end
break -[NTWindowController initWithCols:rows:delegate:]
continue
printf "entry %x\n", [NSMenuCell _cellForKeyEquiv:@""]
kill
quit
EOF
(cd "$Q" && ./guest -vm "$VM" put "$OUT/gdb.cmd" "$T/gdb.cmd") > /dev/null 2>&1
g "chmod 644 $T/gdb.cmd; $NXL -f -o $T/gdb.log /bin/gdb -batch -x $T/gdb.cmd $APP/NeXTerm; cat $T/gdb.log" > "$OUT/gdb.log"
ENTRY=$(sed -n 's/^entry \([0-9a-f]*\)$/\1/p' "$OUT/gdb.log" | tail -1)
if [ -z "$ENTRY" ]; then
  fail "step 1: the app did not reach -[NTWindowController initWithCols:rows:delegate:] (see $OUT/gdb.log)"
elif [ "$ENTRY" = 0 ]; then
  echo "secondinstance: step 1: no cell holds the key equivalent \"\""
else
  LAST=$(grep -E "^(init|dealloc) $ENTRY\$" "$OUT/gdb.log" | tail -1)
  echo "secondinstance: step 1: [NSMenuCell _cellForKeyEquiv:@\"\"] = 0x$ENTRY, last event: ${LAST:-none}"
  case "$LAST" in
    dealloc*) fail "step 1: the key equivalent table holds the freed NSMenuCell 0x$ENTRY for \"\"";;
    init*) ;;
    *) fail "step 1: no traced init of 0x$ENTRY";;
  esac
fi

# ---- step 2: a second instance next to a first one
S0=$(syslog_count)
WATCH=
if [ -n "$PANEL" ]; then panel_watch & WATCH=$!; fi
g "rm -f $T/a1.pid $T/a2.pid $T/a1.log $T/a2.log; $NXL -o $T/a1.log -p $T/a1.pid $APP; sleep 20; $NXL -o $T/a2.log -p $T/a2.pid $APP; sleep 25; \
for p in 1 2; do if [ -f $T/a\$p.pid ] && kill -0 \`cat $T/a\$p.pid\` 2>/dev/null; then echo APP\$p-RUNNING; else echo APP\$p-GONE; fi; done; \
echo ---a2.log; cat $T/a2.log" > "$OUT/launch.txt"
S1=$(syslog_count)
if [ -n "$WATCH" ]; then
  wait "$WATCH"
  P=$(cat "$OUT/panel.txt" 2>/dev/null)
  echo "secondinstance: step 2 -panel: ${P:-no result}"
  case "$P" in PANEL-OPEN*) ;; *) fail "step 2: -panel: ${P:-no result}";; esac
  rm -f "$OUT"/*.ppm
fi
g "for p in 1 2; do if [ -f $T/a\$p.pid ]; then $NXL -k $T/a\$p.pid -t 5; rm -f $T/a\$p.pid; fi; done" > "$OUT/stop.txt"
grep -q APP1-RUNNING "$OUT/launch.txt" || fail "step 2: the first instance is not running"
grep -q APP2-RUNNING "$OUT/launch.txt" || fail "step 2: the second instance died at launch"
if [ -n "$S0" ] && [ -n "$S1" ]; then
  [ "$S0" = "$S1" ] || { g "egrep 'FREED|objc' /usr/adm/messages | tail -$((S1 - S0))" > "$OUT/syslog-new.txt"; cat "$OUT/syslog-new.txt"; fail "step 2: the runtime logged a FREED/objc line ($S0 before, $S1 after)"; }
else
  fail "step 2: cannot count FREED/objc lines in /usr/adm/messages"
fi

if [ "$FAILS" = 0 ]; then echo "SECONDINSTANCE-PASS"; exit 0; fi
echo "SECONDINSTANCE-FAIL ($FAILS failures, logs in $OUT)"; exit 1

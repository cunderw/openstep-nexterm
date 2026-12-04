#!/bin/bash
# secondinstance.sh: a second NeXTerm must start while a first one runs.
#
# Usage: tools/secondinstance.sh -vm VM [-dir NAME] [-out DIR]
#   -vm VM     build VM (never the user's VM)
#   -dir NAME  guest directory /me/nexterm-NAME with tools/nxlaunch and app/NeXTerm.app
#   -out DIR   local folder for logs (default test/gui/out/secondinstance)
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
# The last line is SECONDINSTANCE-PASS or SECONDINSTANCE-FAIL.
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
VM=; NAME=$(basename "$REPO"); OUT=
while [ $# -gt 0 ]; do
  case "$1" in
    -vm) VM=$2; shift 2;;
    -dir) NAME=$2; shift 2;;
    -out) OUT=$2; shift 2;;
    *) echo "usage: $0 -vm VM [-dir NAME] [-out DIR]" >&2; exit 64;;
  esac
done
[ -n "$VM" ] || { echo "secondinstance: -vm VM is required" >&2; exit 64; }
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
g "rm -f $T/a1.pid $T/a2.pid $T/a1.log $T/a2.log; $NXL -o $T/a1.log -p $T/a1.pid $APP; sleep 20; $NXL -o $T/a2.log -p $T/a2.pid $APP; sleep 25; \
for p in 1 2; do if [ -f $T/a\$p.pid ] && kill -0 \`cat $T/a\$p.pid\` 2>/dev/null; then echo APP\$p-RUNNING; else echo APP\$p-GONE; fi; done; \
echo ---a2.log; cat $T/a2.log" > "$OUT/launch.txt"
S1=$(syslog_count)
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

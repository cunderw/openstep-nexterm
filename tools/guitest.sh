#!/bin/bash
# guitest.sh: run one GUI test of NeXTerm.app in a build VM, and diff its screen dumps.
#
# Usage: tools/guitest.sh -vm VM [-dir NAME] [-shot NAME] [-keys FILE] [-timeout SECS] [-out DIR] test/gui/TEST.cmds
#   -vm VM       build VM (vms/VM in openstep-qemu-env). Required: GUI tests never use the user's VM.
#   -dir NAME    guest directory /me/nexterm-NAME, made by "guest-build.sh -vm VM -dir NAME tools" and the app build
#                (default: the base name of this repo or worktree)
#   -shot NAME   after the verbs pass, take a screenshot to openstep-qemu-env/shots/NAME.png
#                (the command file then ends without "quit"; this script stops the app)
#   -keys FILE   real keys through QEMU (vm.py), after the probe. One action per line:
#                  wait-log TEXT SECS   wait until hook.log in the guest holds TEXT (fails at the deadline)
#                  type TEXT            vm.py type TEXT (\n = Return)
#                  key KEY...           vm.py key KEY... (QEMU names: ctrl-c, up, alt_r-b ...)
#                  drag X1 Y1 X2 Y2     press the left button at X1,Y1, move to X2,Y2, release
#                                       (screen pixels, top-left origin; the window frame is in hook.ready)
#                  clickcell COL ROW [N] [shift]
#                                       N left clicks (default 1; 2 is a double click) at the centre
#                                       of cell COL,ROW (0-based), with Shift held when "shift" is given
#                  dragcell C1 R1 C2 R2 [shift]
#                                       press the left button on cell C1,R1, move to C2,R2, release
#                  (cells from the "content" line of hook.ready, the view at the top left; the cell
#                  size from its "cell W H" line, 8x16 pixels when that line is absent)
#                  clickpane LAYOUT ID COL ROW [N]
#                                       N left clicks (default 1) at the centre of cell COL,ROW of
#                                       pane ID (P1, P2, ...): the pane's "at X,Y" from the "pane"
#                                       line of the guest file LAYOUT (a dump-layout of this test,
#                                       written before), plus the "content" line of hook.ready.
#                                       The window must not have moved or resized since the start.
#                  pause SECS
#                  shot NAME            vm.py shot NAME (a screenshot while the test runs, for
#                                       screens that are gone at the end, such as tmux or htop)
#                  check-children       save "ps -axl" to OUT/ps.txt and fail when a child of the app
#                                       is a zombie (STAT Z, <defunct> or <exiting>). OPENSTEP ps does
#                                       not list zombies; the hook verb expect-reaped checks the reap.
#   -timeout S   deadline for the hook result (default 300)
#   -out DIR     local folder for logs and dumps (default test/gui/out/TEST)
#
# Steps: launch with nxlaunch and NEXTERM_TEST, wait for hook.ready, click the window and send a
# probe key until the view gets it (OPENSTEP gives keys to an nxlaunch'd window only after a click),
# run the -keys actions, wait for hook.result, take the shot, stop the app, get each dump named by a
# "dump", "dump-view", "dump-layout", "dump-pane", "dump-profiles", "dump-themes", "dump-colors" or
# "dump-prefs" verb and diff it with test/gui/<dump name>. Every wait has a deadline, and a deadline is a FAIL.
# The last line is GUITEST-PASS or GUITEST-FAIL; the exit status follows it.
#
# The build VM needs what the user's VM has: vim, less, nano, top and ncurses (the
# openstep-pkg recipes of the same names), /etc/termcap with xterm-256color (the termcap entries
# of openstep-dotfiles install.sh), and /usr/local/bin/bash (the openstep-pkg bash recipe) as the
# login shell of "me" (set with niutil -createprop . /users/me shell /usr/local/bin/bash).
# A non-empty app.log (the app's stderr) fails the test. So does a new FREED or objc line in
# /usr/adm/messages (the runtime logs a message to a freed object there), and a command file
# with no checked dump.
#
# NEXTERM_QEMU_ENV names the openstep-qemu-env checkout (default: ../openstep-qemu-env next to the repo).
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
VM=; NAME=$(basename "$REPO"); SHOT=; KEYS=; TIMEOUT=300; OUT=
while [ $# -gt 0 ]; do
  case "$1" in
    -vm) VM=$2; shift 2;;
    -dir) NAME=$2; shift 2;;
    -shot) SHOT=$2; shift 2;;
    -keys) KEYS=$2; shift 2;;
    -timeout) TIMEOUT=$2; shift 2;;
    -out) OUT=$2; shift 2;;
    -*) echo "guitest: unknown option $1" >&2; exit 64;;
    *) break;;
  esac
done
CMDS=${1:-}
case "$CMDS" in /*) ;; ?*) CMDS=$PWD/$CMDS;; esac
case "$KEYS" in /*|"") ;; *) KEYS=$PWD/$KEYS;; esac
[ -n "$VM" ] || { echo "guitest: -vm VM is required (GUI tests never use the user's VM)" >&2; exit 64; }
[ -f "$CMDS" ] || { echo "usage: $0 -vm VM [options] test/gui/TEST.cmds" >&2; exit 64; }
case "$NAME" in *[!A-Za-z0-9._-]*|"") echo "guitest: bad -dir '$NAME'" >&2; exit 64;; esac
Q=${NEXTERM_QEMU_ENV:-$REPO/../openstep-qemu-env}
[ -x "$Q/guest" ] || { echo "guitest: no openstep-qemu-env at $Q (set NEXTERM_QEMU_ENV)" >&2; exit 64; }
[ -S "$Q/vms/$VM/qmp.sock" ] || { echo "guitest: no $Q/vms/$VM/qmp.sock (is $VM running?)" >&2; exit 64; }

TEST=$(basename "$CMDS" .cmds)
CMDDIR=$(cd "$(dirname "$CMDS")" && pwd)
CREL=${CMDDIR#"$REPO"/}   # the folder of the expected dumps, as the log names it
OUT=${OUT:-$REPO/test/gui/out/$TEST}
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
rm -f "$OUT"/*
GD=/me/nexterm-$NAME
T=$GD/gui-$TEST
APP=$GD/app/NeXTerm.app
NXL=$GD/tools/nxlaunch

wait1() { perl -e "select(undef,undef,undef,$1)"; }
say() { echo "guitest: $*"; }
# One client at a time on the agent socket: retry on a refused connection.
g() {
  local i out
  for i in 1 2 3 4 5 6 7 8; do
    out=$(cd "$Q" && ./guest -vm "$VM" "$@" 2>&1)
    case "$out" in *ConnectionRefused*|*"synchronization failed"*) wait1 15;; *) echo "$out"; return;; esac
  done
  echo "$out"
}
vmpy() { (cd "$Q" && python3 ./vm.py -vm "$VM" "$@"); }
# QMP: "qmp SW SH X Y KEY" clicks at screen pixel X,Y (top-left origin), then sends one key (QEMU qcode).
# "qmp SW SH X1 Y1 drag X2 Y2" drags with the left button instead.
# "qmp SW SH X Y cells N SHIFT" clicks N times; "qmp SW SH X1 Y1 cells drag X2 Y2 SHIFT" drags
# (SHIFT 1 holds the Shift key).
qmp() {
  python3 - "$Q/vms/$VM/qmp.sock" "$@" <<'PY'
import json, socket, sys, time
sock, sw, sh, x, y, key = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5]), sys.argv[6]
s = socket.socket(socket.AF_UNIX); s.connect(sock); f = s.makefile('rw')
def cmd(c, a=None):
    m = {"execute": c}
    if a: m["arguments"] = a
    f.write(json.dumps(m) + "\n"); f.flush()
    while True:
        r = json.loads(f.readline())
        if "return" in r or "error" in r: return r
f.readline(); cmd("qmp_capabilities")
def ev(*e): return cmd("input-send-event", {"events": list(e)})
def move(px, py):
    ev({"type": "abs", "data": {"axis": "x", "value": int(px * 32767 / (sw - 1))}},
       {"type": "abs", "data": {"axis": "y", "value": int(py * 32767 / (sh - 1))}})
move(x, y); time.sleep(0.2)
if key == "drag":
    x2, y2 = int(sys.argv[7]), int(sys.argv[8])
    ev({"type": "btn", "data": {"down": True, "button": "left"}}); time.sleep(0.3)
    for i in range(1, 21):
        move(x + (x2 - x) * i // 20, y + (y2 - y) * i // 20); time.sleep(0.05)
    time.sleep(0.3)
    ev({"type": "btn", "data": {"down": False, "button": "left"}})
    sys.exit(0)
def shift(down):
    ev({"type": "key", "data": {"down": down, "key": {"type": "qcode", "data": "shift"}}}); time.sleep(0.1)
if key == "cells":
    # "cells N SHIFT": N clicks; "cells drag X2 Y2 SHIFT": a drag. Shift is "1" or "0".
    if sys.argv[7] == "drag":
        x2, y2, sh_ = int(sys.argv[8]), int(sys.argv[9]), sys.argv[10] == "1"
        if sh_: shift(True)
        ev({"type": "btn", "data": {"down": True, "button": "left"}}); time.sleep(0.3)
        for i in range(1, 21):
            move(x + (x2 - x) * i // 20, y + (y2 - y) * i // 20); time.sleep(0.05)
        time.sleep(0.3)
        ev({"type": "btn", "data": {"down": False, "button": "left"}}); time.sleep(0.1)
        if sh_: shift(False)
        sys.exit(0)
    n, sh_ = int(sys.argv[7]), sys.argv[8] == "1"
    if sh_: shift(True)
    for i in range(n):
        ev({"type": "btn", "data": {"down": True, "button": "left"}}); time.sleep(0.05)
        ev({"type": "btn", "data": {"down": False, "button": "left"}}); time.sleep(0.08)
    if sh_: shift(False)
    sys.exit(0)
ev({"type": "btn", "data": {"down": True, "button": "left"}}); time.sleep(0.1)
ev({"type": "btn", "data": {"down": False, "button": "left"}}); time.sleep(1.0)
k = {"type": "qcode", "data": key}
ev({"type": "key", "data": {"down": True, "key": k}}); time.sleep(0.08)
ev({"type": "key", "data": {"down": False, "key": k}})
PY
}

RESULT=; FAILWHY=
fail() { FAILWHY="$*"; say "FAIL: $*"; }

stop_app() {
  g "touch $T/hook.quit; chmod 666 $T/hook.quit" >/dev/null
  local i
  for i in 1 2 3 4 5 6; do
    wait1 2
    out=$(g "if [ -f $T/app.pid ] && kill -0 \`cat $T/app.pid\` 2>/dev/null; then echo RUNNING; else echo GONE; fi")
    case "$out" in *GONE*) break;; esac
  done
  case "$out" in *RUNNING*) g "$NXL -k $T/app.pid -t 5";; esac
  # A stale pidfile makes a later "nxlaunch -k" signal a wrong process.
  g "rm -f $T/app.pid $T/hook.quit" >/dev/null
}

# ---------------------------------------------------------------- launch
g "if [ ! -d $T ]; then mkdir $T; fi; chmod 777 $T; rm -f $T/hook.* $T/*.dump $T/*.layout $T/*.stats $T/*.view $T/*.profiles $T/*.themes $T/*.colors $T/*.prefs $T/app.log $T/app.pid; [ -x $APP/NeXTerm ] && [ -x $NXL ] && echo HAVE-APP" > "$OUT/precheck.txt"
grep -q "HAVE-APP" "$OUT/precheck.txt" || { cat "$OUT/precheck.txt"; echo "GUITEST-FAIL $TEST: app or nxlaunch missing in $VM:$GD (build first)"; exit 1; }
g put "$CMDS" "$T/test.cmds" >/dev/null
syslog_count() { g 'egrep -c "FREED|objc" /usr/adm/messages' | tr -dc '0-9'; }
SYSLOG0=$(syslog_count)
g "chmod 666 $T/test.cmds; NEXTERM_TEST=$T/test.cmds NEXTERM_TEST_DIR=$T NEXTERM_TEST_PROBE=1 $NXL -u me -o $T/app.log -p $T/app.pid $APP" > "$OUT/launch.txt"
say "launched in $VM: $(tr '\n' ' ' < "$OUT/launch.txt")"

# ---------------------------------------------------------------- ready
READY=
for i in $(seq 1 30); do
  READY=$(g "cat $T/hook.ready 2>/dev/null")
  case "$READY" in *window*) break;; esac
  READY=; wait1 2
done
if [ -z "$READY" ]; then
  fail "no hook.ready after 60 s"
else
  echo "$READY" > "$OUT/hook.ready"
  set -- $(echo "$READY" | awk '/^window/ {print $2, $3, $4, $5} /^screen/ {print $2, $3}' | tr '\n' ' ')
  WX=$1 WY=$2 WW=$3 WH=$4 SW=$5 SH=$6
  set -- $(echo "$READY" | awk '/^content/ {print $2, $3, $4, $5}')
  KX=${1:-0} KY=${2:-0} KW=${3:-0} KH=${4:-0}
  set -- $(echo "$READY" | awk '/^cell/ {print $2, $3}')
  CW=${1:-8} CH=${2:-16}
  CX=$((WX + WW / 2)); CY=$((SH - (WY + WH / 2)))
  # ------------------------------------------------------------ focus probe
  PROBE=
  for try in 1 2 3 4 5 6; do
    wait1 2
    qmp "$SW" "$SH" "$CX" "$CY" z >/dev/null
    for j in 1 2 3; do
      wait1 1.5
      PROBE=$(g "cat $T/hook.probe 2>/dev/null")
      case "$PROBE" in *probe*) break 2;; esac
      PROBE=
    done
    say "probe key not seen after click $try at $CX,$CY"
  done
  if [ -z "$PROBE" ]; then fail "the probe key never reached the view (6 clicks)"
  else say "focus: $PROBE (click $try at $CX,$CY)"; fi
fi

# ---------------------------------------------------------------- real keys
if [ -z "$FAILWHY" ] && [ -n "$KEYS" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue;; esac
    act=${line%% *}; arg=${line#* }
    case "$act" in
      wait-log)
        secs=${arg##* }; text=${arg% *}; ok=
        for i in $(seq 1 $(( (secs + 1) / 2 ))); do
          out=$(g "cat $T/hook.log 2>/dev/null; cat $T/hook.result 2>/dev/null")
          case "$out" in *"$text"*) ok=1; break;; *FAIL*) break;; esac
          wait1 2
        done
        [ -n "$ok" ] || { fail "keys: wait-log '$text' not seen in $secs s"; break; };;
      type) vmpy type "$arg";;
      key) vmpy key $arg;;
      drag) set -- $arg; qmp "$SW" "$SH" "$1" "$2" drag "$3" "$4" >/dev/null;;
      clickcell|dragcell)
        [ "$KW" -gt 0 ] || { fail "keys: $act: no content line in hook.ready"; break; }
        set -- $arg; shf=0
        case " $arg " in *" shift "*) shf=1;; esac
        px=$((KX + $1 * CW + CW / 2)); py=$((SH - (KY + KH) + $2 * CH + CH / 2))
        if [ "$act" = clickcell ]; then
          n=1; case "${3:-}" in [0-9]*) n=$3;; esac
          qmp "$SW" "$SH" "$px" "$py" cells "$n" "$shf" >/dev/null
        else
          qmp "$SW" "$SH" "$px" "$py" cells drag $((KX + $3 * CW + CW / 2)) $((SH - (KY + KH) + $4 * CH + CH / 2)) "$shf" >/dev/null
        fi;;
      clickpane)
        [ "$KW" -gt 0 ] || { fail "keys: clickpane: no content line in hook.ready"; break; }
        set -- $arg; lf=$1 pid=$2 col=$3 row=$4 n=${5:-1}
        # "pane P2 tab 0 36x24 at 346,0 size 312x384 ...": X and Y of the pane's top-left
        set -- $(g "cat $T/$lf 2>/dev/null" | awk -v id="$pid" '$1 == "pane" && $2 == id {split($7, a, ","); print a[1], a[2]}')
        [ $# -eq 2 ] || { fail "keys: clickpane: no pane $pid in $T/$lf"; break; }
        px=$((KX + $1 + col * CW + CW / 2)); py=$((SH - (KY + KH) + $2 + row * CH + CH / 2))
        qmp "$SW" "$SH" "$px" "$py" cells "$n" 0 >/dev/null
        say "keys: clickpane $pid at screen $px,$py";;
      pause) wait1 "$arg";;
      shot) vmpy shot "$arg" >> "$OUT/shot.txt" || { fail "keys: shot $arg failed"; break; };;
      check-children)
        APID=$(g "cat $T/app.pid" | tr -dc '0-9')
        g "ps -axl" > "$OUT/ps.txt"
        awk -v p="$APID" 'NR == 1 || $4 == p' "$OUT/ps.txt" > "$OUT/ps-children.txt"
        say "keys: children of app pid $APID: $(($(wc -l < "$OUT/ps-children.txt") - 1))"
        if [ -z "$APID" ]; then fail "keys: check-children: no app.pid"; break; fi
        if awk 'NR > 1 && ($11 ~ /Z/ || /<defunct>|<exiting>/)' "$OUT/ps-children.txt" | grep . ; then
          fail "keys: check-children: a zombie child of the app (see $OUT/ps-children.txt)"; break
        fi;;
      *) fail "keys: unknown action '$act'"; break;;
    esac
    say "keys: $line"
  done < "$KEYS"
fi

# ---------------------------------------------------------------- result
if [ -z "$FAILWHY" ]; then
  for i in $(seq 1 $(( (TIMEOUT + 2) / 3 ))); do
    RESULT=$(g "cat $T/hook.result 2>/dev/null")
    case "$RESULT" in *PASS*|*FAIL*) break;; esac
    RESULT=; wait1 3
  done
  [ -n "$RESULT" ] || fail "no hook.result after $TIMEOUT s"
  case "$RESULT" in *FAIL*) fail "hook: $RESULT";; esac
fi

if [ -z "$FAILWHY" ] && [ -n "$SHOT" ]; then
  wait1 1
  vmpy shot "$SHOT" > "$OUT/shot.txt" && say "screenshot $(cat "$OUT/shot.txt")"
fi

stop_app
for f in hook.log hook.result hook.probe hook.fail.dump app.log; do
  g get "$T/$f" "$OUT/$f" >/dev/null 2>&1
done

SYSLOG1=$(syslog_count)
if [ -n "$SYSLOG0" ] && [ -n "$SYSLOG1" ] && [ "$SYSLOG1" -gt "$SYSLOG0" ]; then
  g "egrep 'FREED|objc' /usr/adm/messages | tail -$((SYSLOG1 - SYSLOG0))" > "$OUT/syslog-new.txt"
  say "new FREED/objc lines in /usr/adm/messages:"; cat "$OUT/syslog-new.txt"
  [ -n "$FAILWHY" ] || fail "the runtime logged a FREED/objc line ($SYSLOG0 before, $SYSLOG1 after)"
elif [ -z "$SYSLOG0" ] || [ -z "$SYSLOG1" ]; then
  [ -n "$FAILWHY" ] || fail "cannot count FREED/objc lines in /usr/adm/messages"
fi
say "syslog FREED/objc lines: $SYSLOG0 before, $SYSLOG1 after"

if [ -s "$OUT/app.log" ]; then
  say "app.log (the app's stderr):"; head -20 "$OUT/app.log"
  [ -n "$FAILWHY" ] || fail "the app wrote to stderr (app.log)"
fi

# ---------------------------------------------------------------- dumps
CHECKED=0; UNCHECKED=0
if [ -z "$FAILWHY" ]; then
  for d in $(awk '$1 == "dump" || $1 == "dump-view" || $1 == "dump-layout" || $1 == "stats" ||
                 $1 == "dump-profiles" || $1 == "dump-themes" || $1 == "dump-colors" || $1 == "dump-prefs" {print $2}
                 $1 == "dump-pane" {print $3} $1 == "bench-draw" {print $4}' "$CMDS"); do
    b=$(basename "$d")
    g get "$T/$d" "$OUT/$b" >/dev/null 2>&1
    [ -s "$OUT/$b" ] || { fail "dump $d: no file from the guest"; continue; }
    case "$b" in *.stats) say "stats $b: $(tr '\n' ' ' < "$OUT/$b")"; continue;; esac
    if [ -f "$CMDDIR/$b" ]; then
      if diff -u "$CMDDIR/$b" "$OUT/$b" > "$OUT/$b.diff"; then
        say "dump $b: same as $CREL/$b"; CHECKED=$((CHECKED + 1)); rm -f "$OUT/$b.diff"
      else
        fail "dump $b differs from $CREL/$b (see $OUT/$b.diff)"; head -40 "$OUT/$b.diff"
      fi
    else
      say "dump $b: NO EXPECTED FILE $CREL/$b; actual in $OUT/$b"; UNCHECKED=$((UNCHECKED + 1))
    fi
  done
fi

if [ -n "$FAILWHY" ]; then
  [ -f "$OUT/hook.fail.dump" ] && { say "screen at the failure:"; head -30 "$OUT/hook.fail.dump"; }
  echo "GUITEST-FAIL $TEST: $FAILWHY"
  exit 1
fi
if [ "$CHECKED" -eq 0 ]; then
  echo "GUITEST-FAIL $TEST: no dump checked (a test needs at least one dump verb with an expected file); logs in $OUT"
  exit 1
fi
if [ "$UNCHECKED" -gt 0 ]; then
  echo "GUITEST-FAIL $TEST: $UNCHECKED dump(s) without an expected file ($CHECKED checked); logs in $OUT"
  exit 1
fi
echo "GUITEST-PASS $TEST: $CHECKED dump(s) checked; logs in $OUT"
exit 0

#!/bin/bash
# guest-build.sh: copy this repo's sources into an OPENSTEP VM and build them with guest cc.
#
# Usage: tools/guest-build.sh -vm VM|user [-dir NAME] TARGET
#   -vm VM     build VM name (vms/VM in openstep-qemu-env). Required. "-vm user" names the
#              user's VM.
#   -dir NAME  guest directory /me/nexterm-NAME (default: the base name of this repo or worktree)
#   TARGET     tools  builds tools/ntrec and tools/nxlaunch
#              probes builds the probes in test/probes (keylog, fontenc, Hello.app; fgprobe, M3.0;
#                     fontmetrics, defprobe, M4.0; winprobe, M3.3)
#              core   builds test/run_tests from core/ with cc -Wall, runs it, and prints
#                     its "PASS n FAIL m" line (BUILD-OK only when FAIL is 0)
#              app    builds app/NeXTerm.app with app.make (gnumake), against ../core.
#                     It removes the old objects and NeXTerm.app first (a clean build each time).
#                     It writes the build stamp NeXTerm.app/Resources/BUILD: the commit of this
#                     tree, and "dirty" after it when the tree has changes that are not committed.
#
# NEXTERM_QEMU_ENV names the openstep-qemu-env checkout (default: ../openstep-qemu-env next to the repo).
# The script prints BUILD-OK or BUILD-FAILED. Its exit status follows that line,
# because the exit status of ./guest is not reliable.
# A missing -vm or TARGET, or a flag with no value, is a usage error (exit 64) before the script
# contacts any VM.
#
# Guest traps that this script handles:
#   - tar has no -z, so the archive is plain ustar.
#   - mkdir has no -p.
#   - root's umask is 077, so the directory gets mode 777 for the desktop user "me".
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
VM=; NAME=$(basename "$REPO")
while [ $# -gt 0 ]; do
  case "$1" in
    -vm|-dir) [ $# -ge 2 ] || { echo "usage: $0 -vm VM|user [-dir NAME] tools|probes|core|app" >&2; echo "guest-build: $1 needs a value" >&2; exit 64; }
       case "$1" in -vm) VM=$2;; -dir) NAME=$2;; esac; shift 2;;
    -*) echo "usage: $0 -vm VM|user [-dir NAME] tools|probes|core|app" >&2; exit 64;;
    *) break;;
  esac
done
TARGET=${1:-}
[ -n "$VM" ] || { echo "usage: $0 -vm VM|user [-dir NAME] tools|probes|core|app" >&2; echo "guest-build: -vm is required (-vm user names the user's VM)" >&2; exit 64; }
case "$TARGET" in tools|probes|core|app) ;; *) echo "usage: $0 -vm VM|user [-dir NAME] tools|probes|core|app" >&2; exit 64;; esac
# The g function takes an empty VM name as the user's VM.
if [ "$VM" = user ]; then VM=; fi
case "$NAME" in *[!A-Za-z0-9._-]*|"") echo "guest-build: bad -dir '$NAME'" >&2; exit 64;; esac
Q=${NEXTERM_QEMU_ENV:-$REPO/../openstep-qemu-env}
[ -x "$Q/guest" ] || { echo "guest-build: no openstep-qemu-env at $Q (set NEXTERM_QEMU_ENV)" >&2; exit 64; }

case "$TARGET" in
  tools) BUILD='cd tools && cc -O -Wall -o ntrec ntrec.c ../app/ntpty.c -I../app && cc -O -Wall -o nxlaunch nxlaunch.c && chmod 755 ntrec nxlaunch && echo BUILD-OK';;
  probes) BUILD='cd test/probes && cc -O -o keylog keylog.m -framework AppKit -framework Foundation && cc -O -o fontenc fontenc.m -framework AppKit -framework Foundation && cc -O -Wall -o fgprobe fgprobe.c ../../app/ntpty.c -I../../app && cc -O -Wall -o fontmetrics fontmetrics.m -framework AppKit -framework Foundation && cc -O -Wall -o defprobe defprobe.m -framework Foundation && cc -O -Wall -o winprobe winprobe.c && (cd hello && gnumake) && ls -R hello/Hello.app && echo BUILD-OK';;
  core) BUILD='cc -Wall -O -Icore -o test/run_tests core/ntutf8.c core/ntwidth.c core/ntenc.c core/ntparse.c core/ntscreen.c core/ntscroll.c core/ntkeys.c core/ntreply.c core/ntdump.c core/ntselect.c core/ntsearch.c core/ntmouse.c core/nttheme.c -Itest test/run_tests.c test/t_hist.c test/t_select.c test/t_search.c test/t_mouse.c test/t_theme.c && echo COMPILED && test/run_tests -f test/fixtures && echo BUILD-OK';;
  # app.make has no header dependencies: after a change to core/*.h or app/*.h it links stale
  # objects (a struct layout change gave "Malloc-related error" at launch). So every app build
  # is a clean build. It costs about 6 s more than a no-change build (11 s against 5 s).
  # root's umask 077 makes NeXTerm.app mode 700; nxlaunch -u me then gets "Permission denied".
  # The guest egrep has no -i.
  # The stamp comes from the Mac checkout: the guest has no git.
  app) STAMP=$(git -C "$REPO" rev-parse HEAD 2>/dev/null) || STAMP=unknown
       [ -z "$(git -C "$REPO" status --porcelain 2>/dev/null)" ] || STAMP="$STAMP dirty"
       BUILD="cd app && rm -rf obj-* derived_src NeXTerm.app && (gnumake > build.log 2>&1; s=\$?; echo '$STAMP' > NeXTerm.app/Resources/BUILD; chmod -R a+rX NeXTerm.app; egrep warning build.log; exit \$s) && echo build: \`cat NeXTerm.app/Resources/BUILD\` && echo BUILD-OK";;
  *) echo "usage: $0 -vm VM|user [-dir NAME] tools|probes|core|app" >&2; exit 64;;
esac

GD=/me/nexterm-$NAME
TAR=$(mktemp -t nexterm-src)
trap 'rm -f "$TAR"' EXIT
# ustar without macOS metadata files. Raw recordings never leave the Mac.
DIRS=$(cd "$REPO" && for d in app core test tools; do [ -d "$d" ] && echo "$d"; done)
COPYFILE_DISABLE=1 tar --format ustar --exclude 'test/fixtures/local' --exclude '*.o' \
  --exclude 'tools/ntrec' --exclude 'tools/nxlaunch' -cf "$TAR" -C "$REPO" $DIRS ||
  { echo "BUILD-FAILED: tar"; exit 1; }

# One client at a time on the agent socket: retry on a refused connection.
g() {
  local i out
  for i in 1 2 3 4 5 6 7 8; do
    out=$(cd "$Q" && ./guest ${VM:+-vm "$VM"} "$@" 2>&1)
    case "$out" in *ConnectionRefused*|*"synchronization failed"*) perl -e 'select(undef,undef,undef,15)';; *) echo "$out"; return;; esac
  done
  echo "$out"
}

g put "$TAR" "$GD.tar" >/dev/null
out=$(g "if [ ! -d $GD ]; then mkdir $GD; fi; chmod 777 $GD; cd $GD && tar xf $GD.tar && rm -f $GD.tar && chmod -R a+rwX . && $BUILD 2>&1")
echo "$out"
case "$out" in
  *BUILD-OK*) echo "guest-build: $TARGET OK in ${VM:-user VM}:$GD"; exit 0;;
  *) echo "BUILD-FAILED: $TARGET in ${VM:-user VM}:$GD"; exit 1;;
esac

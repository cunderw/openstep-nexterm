#!/bin/bash
# install.sh: copy a built NeXTerm.app from a build VM into /LocalApps of a VM.
#
# Usage: tools/install.sh -from VM [-dir NAME] [-to VM] [-force]
#   -from VM    build VM that holds the app, built in /me/nexterm-NAME/app/NeXTerm.app
#   -dir NAME   guest directory name (default: the base name of this repo or worktree)
#   -to VM      target build VM. Without -to: the USER'S VM (openstep42.img).
#   -force      replace the app even when a NeXTerm process runs in the target
#
# Steps:
#   1. In the build VM: copy the app to /LocalApps/NeXTerm.app (staging; build VMs are disposable),
#      and export it with vm/export.
#   2. In the target: refuse when NeXTerm runs (unless -force); move an old /LocalApps/NeXTerm.app
#      to /private/nexterm-backup/NeXTerm.app.STAMP (outside /LocalApps, so Workspace shows one app).
#   3. vm/import the tar (it keeps its own backup in /private/vmimport/STAMP), then chmod -R a+rX.
#   4. Check that the executable is there and print its size.
# The last line is INSTALL-OK or INSTALL-FAILED; the exit status follows it.
#
# NEXTERM_QEMU_ENV names the openstep-qemu-env checkout (default: ../openstep-qemu-env next to the repo).
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
FROM=; TO=; NAME=$(basename "$REPO"); FORCE=
while [ $# -gt 0 ]; do
  case "$1" in
    -from) FROM=$2; shift 2;;
    -to) TO=$2; shift 2;;
    -dir) NAME=$2; shift 2;;
    -force) FORCE=1; shift;;
    *) echo "usage: $0 -from VM [-dir NAME] [-to VM] [-force]" >&2; exit 64;;
  esac
done
[ -n "$FROM" ] || { echo "usage: $0 -from VM [-dir NAME] [-to VM] [-force]" >&2; exit 64; }
case "$NAME" in *[!A-Za-z0-9._-]*|"") echo "install: bad -dir '$NAME'" >&2; exit 64;; esac
Q=${NEXTERM_QEMU_ENV:-$REPO/../openstep-qemu-env}
[ -x "$Q/guest" ] || { echo "install: no openstep-qemu-env at $Q (set NEXTERM_QEMU_ENV)" >&2; exit 64; }
APP=/me/nexterm-$NAME/app/NeXTerm.app
DEST=/LocalApps/NeXTerm.app
TARGET=${TO:-user VM}

wait1() { perl -e 'select(undef,undef,undef,15)'; }
# One client at a time on the agent socket (the user's VM especially): retry a refused connection.
g() {
  local vm=$1 i out; shift
  for i in 1 2 3 4 5 6 7 8; do
    out=$(cd "$Q" && ./guest ${vm:+-vm "$vm"} "$@" 2>&1)
    case "$out" in *ConnectionRefused*|*"synchronization failed"*) wait1;; *) echo "$out"; return;; esac
  done
  echo "$out"
}
die() { echo "install: $*"; echo "INSTALL-FAILED"; exit 1; }

out=$(g "$FROM" "if [ ! -x $APP/NeXTerm ]; then echo NO-APP; exit 0; fi; if [ ! -d /LocalApps ]; then mkdir /LocalApps; chmod 755 /LocalApps; fi; rm -rf $DEST && cp -r $APP $DEST && chmod -R a+rX $DEST && echo STAGED")
case "$out" in *STAGED*) ;; *NO-APP*) die "no built app at $FROM:$APP";; *) echo "$out"; die "staging in $FROM failed";; esac

TAR=$(mktemp -t nexterm-install) || exit 1
trap 'rm -f "$TAR"' EXIT
(cd "$Q" && vm/export "$FROM" $DEST >| "$TAR") || die "vm/export from $FROM failed"
tar tf "$TAR" | grep -q '^LocalApps/NeXTerm.app/NeXTerm$' || die "the export has no LocalApps/NeXTerm.app/NeXTerm"

stamp=$(date +%Y%m%d-%H%M%S)
out=$(g "$TO" "ps -axc | egrep ' NeXTerm\$' && echo RUNNING")
case "$out" in *RUNNING*) [ -n "$FORCE" ] || die "NeXTerm runs in the $TARGET; quit it first (or use -force)";; esac
out=$(g "$TO" "if [ ! -d /LocalApps ]; then mkdir /LocalApps; chmod 755 /LocalApps; fi; if [ -d $DEST ]; then if [ ! -d /private/nexterm-backup ]; then mkdir /private/nexterm-backup; fi; mv $DEST /private/nexterm-backup/NeXTerm.app.$stamp && echo MOVED; else echo NONE; fi")
case "$out" in
  *MOVED*) echo "install: old app moved to $TARGET:/private/nexterm-backup/NeXTerm.app.$stamp";;
  *NONE*) echo "install: no old app in $TARGET";;
  *) echo "$out"; die "backup of the old app failed";;
esac
(cd "$Q" && vm/import ${TO:+-vm "$TO"} "$TAR") || die "vm/import into $TARGET failed"
out=$(g "$TO" "chmod -R a+rX $DEST; ls -l $DEST/NeXTerm $DEST/Resources/Info-nextstep.plist; [ -x $DEST/NeXTerm ] && echo HAVE-APP")
echo "$out"
case "$out" in *HAVE-APP*) ;; *) die "no $DEST/NeXTerm in $TARGET after the import";; esac
echo "INSTALL-OK $TARGET:$DEST"

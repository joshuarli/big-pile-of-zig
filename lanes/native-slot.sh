#!/bin/sh
# usage: native.sh <command...> -- runs the command holding one of 2 shared native slots; waits while /Users/josh/repos/big-pile-of-zig/.work/lanes/pause exists
d=/Users/josh/repos/big-pile-of-zig/.work/lanes/slots
mkdir -p "$d"
while :; do
  if [ ! -e /Users/josh/repos/big-pile-of-zig/.work/lanes/pause ]; then
    for s in $(seq 1 2); do
      if mkdir "$d/$s" 2>/dev/null; then
        echo $$ > "$d/$s/pid"
        trap 'rm -r "$d/$s"' EXIT INT TERM
        "$@"; rc=$?
        exit $rc
      fi
      p=$(cat "$d/$s/pid" 2>/dev/null); if [ -n "$p" ] && ! kill -0 "$p" 2>/dev/null; then rm -r "$d/$s"; fi
    done
  fi
  sleep 10
done

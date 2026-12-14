#!/bin/sh
# usage: build.sh <command...> -- runs the command holding one of 4 shared build slots; waits while /Users/josh/repos/big-pile-of-zig/.work/lanes/pause exists
d=/Users/josh/repos/big-pile-of-zig/.work/lanes/build-slots
mkdir -p "$d"
top=$(git rev-parse --show-toplevel 2>/dev/null) && [ -z "$ZIG_GLOBAL_CACHE_DIR" ] && export ZIG_GLOBAL_CACHE_DIR="$top/.work/zig-global"
while :; do
  if [ ! -e /Users/josh/repos/big-pile-of-zig/.work/lanes/pause ]; then
    for s in $(seq 1 4); do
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

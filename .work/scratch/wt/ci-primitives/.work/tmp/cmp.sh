#!/bin/sh
# usage: cmp.sh OLD_SCRIPT TABLE NEW_ENTRY PATHLIST OUT
set -eu
old=$1; table=$2; new=$3; list=$4; out=$5
export old table new
: > "$out"
tr '\n' '\0' < "$list" | nice -n 19 xargs -0 -n 1 -P 6 sh -c '
  p=$1
  o=$(printf "%s\n" "$p" | "$old" paths "$table" 2>&1 | tr "\n" ",")
  n=$("$new" paths "$table" "$p" 2>&1 | head -n 1 | tr "\n" ",")
  printf "%s\t%s\t%s\n" "$o" "$n" "$p"
' _ >> "$out"

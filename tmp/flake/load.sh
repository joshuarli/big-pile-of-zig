#!/bin/sh
# usage: load.sh COUNT SECONDS — run COUNT busy loops, stop them after SECONDS
count=$1 secs=$2
pids=
i=0
while [ "$i" -lt "$count" ]; do
  yes >/dev/null &
  pids="$pids $!"
  i=$((i + 1))
done
sleep "$secs"
kill $pids

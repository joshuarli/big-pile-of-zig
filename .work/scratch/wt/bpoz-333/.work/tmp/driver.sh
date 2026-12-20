#!/bin/sh
cd /home/josh/repos/big-pile-of-zig/.work/wt/bpoz-333
for spec in "old_inject 5" "old 50" "new_inject 50" "new 60"; do
  set -- $spec
  sh .work/tmp/stress.sh "$1" "$2" 2>&1
done
echo "=== lint"
sh ./zig build lint --summary none >.work/tmp/lint.log 2>&1
echo "lint exit $?"; tail -20 .work/tmp/lint.log
echo "=== DONE"

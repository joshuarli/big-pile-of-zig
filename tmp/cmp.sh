#!/bin/sh
# usage: cmp.sh file...   compares zxsh vs rust xsh run
. /Users/josh/repos/big-pile-of-zig/.work/tmp/env.sh
Z=/Users/josh/repos/big-pile-of-zig/apps/zxsh/zig-out/bin/zxsh
for f in "$@"; do
  $Z "$f" >z.out 2>z.err; ze=$?
  $X "$f" >x.out 2>x.err; xe=$?
  sed "s#$Z#EXE#" z.err > z.err2; sed "s#$X#EXE#" x.err > x.err2
  if [ $ze = $xe ] && cmp -s z.out x.out && cmp -s z.err2 x.err2; then echo "MATCH $f"; else echo "DIFF $f (zxsh $ze, rust $xe)"; diff z.out x.out | head -10; diff z.err2 x.err2 | head -20; fi
done

#!/bin/sh
# usage: stress.sh variant runs   (run under the build-slot flock)
set -u
W=/home/josh/repos/big-pile-of-zig/.work/wt/bpoz-333
cd "$W"
v=$1; n=$2
cp "$W/.work/tmp/variants/$v.zig" libs/rootfs/tests/root_test.zig
sh ./zig build test-unit -Dmodule=rootfs -j8 --summary none >"$W/.work/tmp/build-$v.log" 2>&1
echo "build $v exit $?"
bin=""
for c in $(fd -t x -a '^test$' .zig-cache); do
  if rg -aq 'a symlink swap race cannot escape' "$c"; then
    if [ -z "$bin" ] || [ "$c" -nt "$bin" ]; then bin=$c; fi
  fi
done
echo "binary: $bin"
[ -n "$bin" ] || exit 2
mkdir -p "$W/.work/tmp/stress"
pass=0; fail=0; i=0
while [ $i -lt $n ]; do
  i=$((i+1))
  if "$bin" >"$W/.work/tmp/stress/out-$v.log" 2>&1; then pass=$((pass+1)); else fail=$((fail+1)); cp "$W/.work/tmp/stress/out-$v.log" "$W/.work/tmp/stress/fail-$v-$i.log"; fi
done
echo "variant=$v runs=$n pass=$pass fail=$fail"

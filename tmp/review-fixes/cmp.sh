#!/bin/sh
X=/Users/josh/repos/big-pile-of-zig/.work/tmp/xsh-oracle/rev-389b6ab570f1ac8dd39645d4c909af0413895908/target/aarch64-apple-darwin/verification/xsh
Z=/Users/josh/repos/big-pile-of-zig/.work/wt/review-fixes/apps/zxsh/zig-out/bin/zxsh
B=/Users/josh/repos/big-pile-of-zig/.work/tmp/main-rf/bin/zxsh
f="$1"; shift
E=/Users/josh/repos/big-pile-of-zig/.work/tmp/review-fixes/err.$$
for n in X Z B; do
  eval bin=\$$n
  out=$(cd "$(dirname "$f")" && timeout 20 "$bin" "$(basename "$f")" "$@" 2>$E); rc=$?
  printf '== %s rc=%s\n' "$n" "$rc"
  [ -n "$out" ] && printf '%s\n' "$out" | head -30 | sed 's/^/  out| /'
  [ -s $E ] && head -12 $E | sed 's/^/  err| /'
done
rm -f $E

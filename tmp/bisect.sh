#!/bin/sh
cd apps/zxsh && ../../zig build >/dev/null 2>&1 || exit 125
out=$(zig-out/bin/zxsht check /Users/josh/repos/big-pile-of-zig/.work/tmp/bisect-min.xsh 2>&1)
case "$out" in *"failed verification"*) exit 1;; esac
exit 0

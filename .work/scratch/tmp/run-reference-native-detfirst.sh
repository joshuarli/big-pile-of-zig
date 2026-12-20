#!/bin/sh
set -eu
rt=/home/josh/repos/big-pile-of-zig/.work/tmp/xsh-reference-runtime/rev-065c8f9889fd66af89a88f73cb46bd0fcc00a312
out=/home/josh/repos/big-pile-of-zig/.work/tmp/reference-native-detfirst
mkdir -p "$out" "$rt/.work/tmp"
chmod 755 "$rt/.work" "$rt/.work/tmp"
cd "$rt"
export HOME=/home/compat
export TMPDIR=/tmp
umask 022
set +e
./target/x86_64-unknown-linux-musl/verification/xsht test --events-jsonl "$out/events.jsonl" >"$out/stdout.log" 2>"$out/stderr.log"
rc=$?
set -e
printf '%s\n' "$rc" >"$out/status"
exit "$rc"

#!/bin/sh
# Inert, standalone unit proof. No production graph or real host operations.
# Invocation: sh .github/proof/bpoz301-netfake-module.sh /absolute/new/output
set -eu
test "$#" = 1 || { echo "usage: $0 /absolute/new/output" >&2; exit 2; }
out=$1
case "$out" in /*) ;; *) exit 2 ;; esac
test "$(uname -s)" = Linux
test "$(uname -m)" = x86_64
test -z "$(git status --porcelain)"
mkdir -- "$out"
git rev-parse HEAD > "$out/source"
git rev-parse HEAD^{tree} > "$out/tree"
sha256sum apps/zxsh/src/test_netlink_fake.zig apps/zxsh/src/host_linux_net.zig apps/zxsh/src/test_linux_fake.zig libs/sys/src/root.zig toolchain/SHA256SUMS > "$out/source.sha256"
uname -a > "$out/host"
./zig version > "$out/zig-version"
test "$(cat "$out/zig-version")" = 0.17.1
# Select only the eight pure recorded tests. Do not build or run eval/CLI or
# imported live-host tests. The pinned launcher validates the actual compiler.
if ./zig test -target x86_64-linux-musl -O ReleaseSafe -lc -static \
    --dep sys -Mroot=apps/zxsh/src/test_netlink_fake.zig -Msys=libs/sys/src/root.zig \
    --test-filter 'recorded ' --test-no-exec -femit-bin="$out/native-test" \
    --cache-dir "$out/cache" --global-cache-dir "$out/global-cache" \
    > "$out/build.log" 2>&1; then
    printf '0\n' > "$out/build.status"
else
    status=$?; printf '%s\n' "$status" > "$out/build.status"; cat "$out/build.log"; exit "$status"
fi
test -s "$out/native-test"
sha256sum "$out/native-test" > "$out/native-test.sha256"
readelf -h -l -d "$out/native-test" > "$out/native-test.elf"
grep -q 'Advanced Micro Devices X86-64' "$out/native-test.elf"
if grep -Eq 'INTERP|NEEDED' "$out/native-test.elf"; then exit 1; fi
if "$out/native-test" > "$out/run.log" 2>&1; then
    printf '0\n' > "$out/run.status"
else
    status=$?; printf '%s\n' "$status" > "$out/run.status"; cat "$out/run.log"; exit "$status"
fi
# Reject a filtered-empty, partial, skipped or extraneous test inventory.
test "$(grep -Ec '^([1-8])/8 .*\.\.\.OK$' "$out/run.log")" = 8
grep -Fx 'All 8 tests passed.' "$out/run.log"
test "$(grep -F 'recorded generic requests match exact protocol flags command payload order and errno...OK' "$out/run.log" | wc -l)" = 1
test "$(grep -F 'recorded parser rejects malformed unknown binary replies and later malformed lines...OK' "$out/run.log" | wc -l)" = 1
test "$(grep -F 'recorded multicast delivery consumes per socket including errno and never reaches live transport...OK' "$out/run.log" | wc -l)" = 1
test "$(grep -F 'recorded route acknowledgement uses strict production decoder for pinned malformed and size controls...OK' "$out/run.log" | wc -l)" = 1
test "$(grep -F 'recorded fixture arena releases all backing allocations on failure...OK' "$out/run.log" | wc -l)" = 1
test "$(grep -F 'recorded registry admission replacement and membership survive allocation failure...OK' "$out/run.log" | wc -l)" = 1
test "$(grep -F 'recorded receive request and payload allocations retain cursor and ownership on failure...OK' "$out/run.log" | wc -l)" = 1
test "$(grep -F 'recorded truncated receive owns its exact visible prefix on allocation failure...OK' "$out/run.log" | wc -l)" = 1
sha256sum -c "$out/native-test.sha256"
sha256sum -c "$out/source.sha256"
test "$(git rev-parse HEAD)" = "$(cat "$out/source")"
test -z "$(git status --porcelain)"
cat "$out/run.log"

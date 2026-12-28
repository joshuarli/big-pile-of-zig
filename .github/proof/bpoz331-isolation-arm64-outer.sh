#!/bin/sh
# Runs inside the existing disposable #217 qualification envelope.
set -eu
unset BPOZ_ISOLATED_PROBE
probe=/probe-source/tests/gates/linux/probe.xsh
alt=/out/alternative
mkdir "$alt"
status=0
# The original outer Python probe and unchanged Zig isolation consumer,
# including its original sentinel and native profile status, remain required.
sh /src-ro/tests/gates/linux/container-inner.sh >"$alt/original.log" 2>&1 || status=$?
printf '%s\n' "$status" >"$alt/original.status"
cat "$alt/original.log"
[ "$status" -eq 0 ] || exit "$status"
grep -Fx 'gate linux: PASS; loopback TCP and AF_UNIX work while external TCP is unreachable' /out/linux-qualification/logs/outer-isolation.log
jaq -e '
 .revision == "8dbf435a7395f410bd80535aa3b8144b60ff22da" and
 .compiler == "0.17.1" and .execution == "native" and
 (.target | startswith("aarch64-linux")) and (.target | endswith("-musl"))
' /out/linux-qualification/results.json >/dev/null
jaq -e '
 .capabilities.libc == "musl" and .counts.native == 1 and .counts.pass == 1 and
 .counts.fail == 0 and .counts.skip == 0 and .counts.unavailable == 0 and
 .profiles == [{"profile":"isolation","execution":"native","status":"pass","detail":"exit 0; see logs/isolation.log"}]
' /out/linux-qualification/results.json >/dev/null

private=$(mktemp -d /tmp/bpoz331-alternative.XXXXXXXX)
trap 'rm -rf "$private"' EXIT
mkdir "$private/hidden"
touch "$private/hidden/marker"
net=$(readlink /proc/self/ns/net)
mnt=$(readlink /proc/self/ns/mnt)
printf '%s\n' "$net" >"$alt/outer-netns"
printf '%s\n' "$mnt" >"$alt/outer-mntns"
ip -o link show >"$alt/outer-links"
# Only guarded negative calls outside the inner namespace; the container
# also has no network. Neither call can reach the external-connect branch.
for arm in rust zig; do
    case "$arm" in rust) runtime=/products/rust/xsh ;; zig) runtime=/products/zig/zxsh ;; esac
    "$runtime" --version >"$alt/$arm-version"
    if [ "$arm" = zig ]; then grep -F 8dbf435a7395f410bd80535aa3b8144b60ff22da "$alt/$arm-version" >/dev/null; fi
    status=0
    "$runtime" "$probe" "$private/hidden" >"$alt/$arm-visible.stdout" 2>"$alt/$arm-visible.stderr" || status=$?
    printf '%s\n' "$status" >"$alt/$arm-visible.status"
    [ "$status" -eq 1 ]
    [ ! -s "$alt/$arm-visible.stdout" ]
    [ "$(cat "$alt/$arm-visible.stderr")" = 'gate linux: FAIL; the denied source is visible inside the isolated namespace' ]
    status=0
    "$runtime" "$probe" >"$alt/$arm-no-opt-in.stdout" 2>"$alt/$arm-no-opt-in.stderr" || status=$?
    printf '%s\n' "$status" >"$alt/$arm-no-opt-in.status"
    [ "$status" -eq 1 ]
    [ ! -s "$alt/$arm-no-opt-in.stdout" ]
    [ "$(cat "$alt/$arm-no-opt-in.stderr")" = 'gate linux: FAIL; isolation probe requires the qualified gate opt-in' ]
done
status=0
timeout 60 /src-ro/tests/gates/linux/sandbox-exec \
    -p "(deny file-read* (subpath \"$private/hidden\"))" \
    sh /driver/.github/proof/bpoz331-isolation-inner.sh "$net" "$mnt" "$private/hidden" \
    >"$alt/inner.log" 2>&1 || status=$?
printf '%s\n' "$status" >"$alt/inner.status"
cat "$alt/inner.log"
# Ensure private denied-marker mount never changed the outer file.
[ -f "$private/hidden/marker" ]
[ "$(readlink /proc/self/ns/net)" = "$net" ]
[ "$(readlink /proc/self/ns/mnt)" = "$mnt" ]
[ "$status" -eq 0 ] || exit "$status"
[ "$(cat "$alt/inner.complete")" = 'python-socketpair-named-stream-rust-zig-pass' ]
printf '%s\n' 'original-and-alternative-native-isolation-pass' >"$alt/gate.complete"

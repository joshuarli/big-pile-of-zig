#!/bin/sh
# Called ONLY by the unchanged #217 shim with its private deny path.
set -eu
test "$#" -eq 3
outer_net=$1
outer_mnt=$2
hidden=$3
alt=/out/alternative
probe=/probe-source/tests/gates/linux/probe.xsh
success='gate linux: PASS; loopback TCP and AF_UNIX work while external TCP is unreachable'
net=$(readlink /proc/self/ns/net)
mnt=$(readlink /proc/self/ns/mnt)
printf '%s\n' "$net" >"$alt/inner-netns"
printf '%s\n' "$mnt" >"$alt/inner-mntns"
[ "$net" != "$outer_net" ] || { echo 'needs_environment: network namespace was not changed'; exit 77; }
[ "$mnt" != "$outer_mnt" ] || { echo 'needs_environment: mount namespace was not changed'; exit 77; }
ip -o link show >"$alt/inner-links"
[ "$(awk -F ': ' '{print $2}' "$alt/inner-links")" = lo ] || {
    echo 'needs_environment: inner namespace has non-loopback links'; exit 77;
}
ip -o addr show >"$alt/inner-addresses"
ip -4 route show table main >"$alt/inner-ipv4-routes"
[ ! -s "$alt/inner-ipv4-routes" ] || {
    echo 'needs_environment: unexpected inner IPv4 routes'; exit 77;
}
ip -6 route show table main >"$alt/inner-ipv6-routes" 2>"$alt/inner-ipv6-route.stderr" || :
[ ! -s "$alt/inner-ipv6-routes" ] || {
    echo 'needs_environment: unexpected inner IPv6 routes'; exit 77;
}
status=0
ip route get 1.1.1.1 >"$alt/inner-route-get.stdout" 2>"$alt/inner-route-get.stderr" || status=$?
printf '%s\n' "$status" >"$alt/inner-route-get.status"
[ "$status" -ne 0 ] || { echo 'needs_environment: external IPv4 has a route'; exit 77; }
[ ! -e "$hidden/marker" ] || { echo 'FAIL: marker visible in nested mount namespace'; exit 1; }

# Now actual original socketpair control can safely run. No external TCP
# attempted in ordinary/outer context; outer --network none is containment.
status=0
python3 /src-ro/tests/gates/linux/probe.py "$hidden" >"$alt/python.stdout" 2>"$alt/python.stderr" || status=$?
printf '%s\n' "$status" >"$alt/python.status"
[ "$status" -eq 0 ]
[ ! -s "$alt/python.stderr" ]
[ "$(cat "$alt/python.stdout")" = "$success" ]

# Independent named abstract stream witness is stronger than socketpair;
# retain both original and alternative controls, never relabel them.
status=0
python3 -I - <<'PY' >"$alt/named-python.stdout" 2>"$alt/named-python.stderr" || status=$?
import os, socket, sys
try:
    with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as listener:
        listener.settimeout(5)
        listener.bind("\0bpoz-own-probe-" + str(os.getpid()))
        listener.listen(1)
        with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as client:
            client.settimeout(5)
            client.connect(listener.getsockname())
            accepted, _ = listener.accept()
            with accepted:
                accepted.settimeout(5)
                client.sendall(b"peer")
                assert accepted.recv(4) == b"peer"
    print("independent named abstract AF_UNIX stream exchanged exact bytes")
except OSError as error:
    print("needs_environment: " + str(error), file=sys.stderr)
    raise SystemExit(77)
PY
printf '%s\n' "$status" >"$alt/named-python.status"
[ "$status" -eq 0 ] || { cat "$alt/named-python.stderr"; exit "$status"; }
grep -Fx 'independent named abstract AF_UNIX stream exchanged exact bytes' "$alt/named-python.stdout"

# Opt-in permitted only here, after actual namespace and independent positive
# controls. Both exact source-bound runners execute identical probe bytes.
export BPOZ_ISOLATED_PROBE=1
for arm in rust zig; do
    case "$arm" in rust) runtime=/products/rust/xsh ;; zig) runtime=/products/zig/zxsh ;; esac
    status=0
    "$runtime" "$probe" "$hidden" >"$alt/$arm.stdout" 2>"$alt/$arm.stderr" || status=$?
    printf '%s\n' "$status" >"$alt/$arm.status"
    cat "$alt/$arm.stdout" "$alt/$arm.stderr"
    [ "$status" -eq 0 ]
    [ ! -s "$alt/$arm.stderr" ]
    [ "$(cat "$alt/$arm.stdout")" = "$success" ]
done
[ ! -e "$hidden/marker" ]
printf '%s\n' 'python-socketpair-named-stream-rust-zig-pass' >"$alt/inner.complete"

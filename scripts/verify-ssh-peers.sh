#!/bin/sh
# SSH interoperability lane: pinned OpenSSH and Dropbear servers plus a
# malformed-KEXINIT fixture, driven by the exported libs/ssh module.
set -eu

script_dir=$(unset CDPATH; cd "$(dirname "$0")" && pwd)
root=$(unset CDPATH; cd "$script_dir/.." && pwd)
cd "$root"

peers_dir="$root/tests/peers/ssh"
work="$root/.work/tmp/ssh-peers"
out="$work/out"
keys="$work/keys"
logs="$work/logs"
results="$work/results.jsonl"

# Pins are fixed in the Dockerfiles and entry scripts under tests/peers/ssh:
# alpine 3.23 digest, openssh-server 10.2_p1-r1, dropbear 2025.88-r1.
openssh_image=bpoz71-openssh:10.2_p1-r1
dropbear_image=bpoz71-dropbear:2025.88-r1
openssh_container=bpoz71-verify-openssh
dropbear_container=bpoz71-verify-dropbear
malformed_pid=

pass=0
skip=0
fail=0

note() { printf 'ssh-peers: %s\n' "$1"; }

release() {
    if [ -n "$malformed_pid" ]; then
        kill "$malformed_pid" 2>/dev/null || true
        wait "$malformed_pid" 2>/dev/null || true
    fi
    docker rm -f "$openssh_container" "$dropbear_container" >/dev/null 2>&1 || true
}

finish() {
    status=$1
    signal=${2:-}
    trap - EXIT INT TERM HUP
    release
    if [ -n "$signal" ]; then
        note "interrupted by $signal; scratch kept at $work"
        trap - "$signal"
        kill -s "$signal" "$$"
        status=1
    fi
    exit "$status"
}
trap 'finish "$?"' EXIT
trap 'finish "" INT' INT
trap 'finish "" TERM' TERM

record() {
    peer=$1
    scenario=$2
    status=$3
    code=$4
    logfile=$5
    jaq -n -c \
        --arg peer "$peer" --arg scenario "$scenario" --arg status "$status" \
        --argjson exit_code "$code" --arg log "$logfile" \
        "{peer: \$peer, scenario: \$scenario, status: \$status, exit_code: \$exit_code, log: \$log}" \
        >> "$results"
}

run_case() {
    peer=$1
    scenario=$2
    logfile=$3
    shift 3
    log="$logs/$logfile"
    code=0
    timeout 90 "$@" > "$log" 2>&1 || code=$?
    if [ "$code" -ne 0 ]; then
        note "FAIL $peer/$scenario exit $code, see $log"
        cat "$log" >&2
        fail=$((fail + 1))
        record "$peer" "$scenario" failed "$code" "$logfile"
        return 0
    fi
    verdict=$(awk '/^ssh-peers: .*: PASS$/ { v = "passed" } /^ssh-peers: .*: SKIP / { v = "skipped" } END { print v }' "$log")
    case "$verdict" in
        passed)
            note "PASS $peer/$scenario"
            pass=$((pass + 1))
            record "$peer" "$scenario" passed "$code" "$logfile"
            ;;
        skipped)
            note "SKIP $peer/$scenario"
            cat "$log" >&2
            skip=$((skip + 1))
            record "$peer" "$scenario" skipped "$code" "$logfile"
            ;;
        *)
            note "FAIL $peer/$scenario produced no verdict, see $log"
            cat "$log" >&2
            fail=$((fail + 1))
            record "$peer" "$scenario" failed "$code" "$logfile"
            ;;
    esac
}

peer_port() {
    mapping=$(docker port "$1" 22/tcp)
    printf '%s\n' "$mapping" | awk -F: 'NF > 0 { print $NF }'
}

build_image() {
    label=$1
    dockerfile=$2
    image=$3
    logfile=$4
    note "building pinned $label image"
    if ! timeout 600 docker build -f "$peers_dir/$dockerfile" -t "$image" "$peers_dir" > "$logs/$logfile" 2>&1; then
        cat "$logs/$logfile" >&2
        note "FAIL building $label image"
        finish 1
    fi
}

if ! command -v docker >/dev/null 2>&1; then
    note "UNAVAILABLE docker is not on PATH"
    finish 1
fi
if ! timeout 60 docker info >/dev/null 2>&1; then
    note "UNAVAILABLE docker daemon is not reachable"
    finish 1
fi

rm -rf "$work"
mkdir -p "$out" "$keys" "$logs"

build_image OpenSSH Dockerfile.openssh "$openssh_image" build-openssh.log
build_image Dropbear Dockerfile.dropbear "$dropbear_image" build-dropbear.log

note "building ssh peer consumer"
if ! timeout 600 ./zig build --build-file tests/peers/ssh/build.zig --prefix "$out" > "$logs/build-consumer.log" 2>&1; then
    cat "$logs/build-consumer.log" >&2
    note "FAIL building consumer"
    finish 1
fi
consumer="$out/bin/ssh-peer-consumer"

ssh_keygen=/usr/bin/ssh-keygen
if [ ! -x "$ssh_keygen" ]; then ssh_keygen=ssh-keygen; fi
"$ssh_keygen" -q -t ed25519 -N '' -f "$keys/host_ed25519"
"$ssh_keygen" -q -t ed25519 -N '' -f "$keys/user_ed25519"
cp "$keys/user_ed25519.pub" "$keys/authorized_keys"
cat > "$keys/sshd_config" <<'CONFIG'
Port 22
ListenAddress 0.0.0.0
HostKey /keys/host_ed25519
AuthorizedKeysFile /keys/authorized_keys
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin yes
StrictModes no
LogLevel ERROR
PrintMotd no
KexAlgorithms mlkem768x25519-sha256,curve25519-sha256
HostKeyAlgorithms ssh-ed25519
Ciphers chacha20-poly1305@openssh.com,aes256-gcm@openssh.com,aes128-gcm@openssh.com
CONFIG

note "generating pinned Dropbear host key"
if ! timeout 120 docker run --rm --entrypoint dropbearkey -v "$keys:/keys" \
    "$dropbear_image" -t ed25519 -f /keys/dropbear_host_ed25519 \
    > "$logs/dropbear-keygen.log" 2>&1; then
    cat "$logs/dropbear-keygen.log" >&2
    note "FAIL generating Dropbear host key"
    finish 1
fi

docker rm -f "$openssh_container" >/dev/null 2>&1 || true
docker rm -f "$dropbear_container" >/dev/null 2>&1 || true
if ! timeout 120 docker run -d --rm --name "$openssh_container" -p 127.0.0.1::22 \
    -v "$keys:/keys:ro" -v "$keys/sshd_config:/etc/ssh/sshd_config:ro" \
    "$openssh_image" > "$logs/openssh-container.log" 2>&1; then
    cat "$logs/openssh-container.log" >&2
    note "FAIL starting OpenSSH peer"
    finish 1
fi
if ! timeout 120 docker run -d --rm --name "$dropbear_container" -p 127.0.0.1::22 \
    -v "$keys:/keys:ro" "$dropbear_image" > "$logs/dropbear-container.log" 2>&1; then
    cat "$logs/dropbear-container.log" >&2
    note "FAIL starting Dropbear peer"
    finish 1
fi
openssh_port=$(peer_port "$openssh_container")
dropbear_port=$(peer_port "$dropbear_container")
if [ -z "$openssh_port" ] || [ -z "$dropbear_port" ]; then
    note "FAIL reading peer ports"
    finish 1
fi

for scenario in handshake host-key-reject exec cancel; do
    run_case openssh "$scenario" "openssh-$scenario.log" \
        "$consumer" run-peer openssh 127.0.0.1 "$openssh_port" root \
        "$keys/user_ed25519" "$keys/host_ed25519.pub" "$scenario"
done
for scenario in handshake host-key-reject exec cancel; do
    run_case dropbear "$scenario" "dropbear-$scenario.log" \
        "$consumer" run-peer dropbear 127.0.0.1 "$dropbear_port" root \
        "$keys/user_ed25519" "$keys/dropbear_host_ed25519.pub" "$scenario"
done

note "starting malformed KEXINIT fixture"
"$consumer" serve-malformed 0 > "$logs/malformed-fixture.log" 2>&1 &
malformed_pid=$!
fixture_port=
attempt=0
while [ "$attempt" -lt 20 ]; do
    fixture_port=$(awk '/listening on [0-9]+/ { for (i = 1; i <= NF; i++) if ($i == "on") { print $(i + 1); exit } }' "$logs/malformed-fixture.log")
    if [ -n "$fixture_port" ]; then break; fi
    attempt=$((attempt + 1))
    sleep 1
done
if [ -z "$fixture_port" ]; then
    note "FAIL malformed fixture did not report a port"
    cat "$logs/malformed-fixture.log" >&2
    finish 1
fi
run_case malformed kexinit-reject malformed-kexinit.log \
    "$consumer" run-malformed 127.0.0.1 "$fixture_port"

jaq -s --argjson pass "$pass" --argjson skip "$skip" --argjson fail "$fail" \
    "{pass: \$pass, skip: \$skip, fail: \$fail, cases: .}" "$results" > "$work/results.json.tmp"
mv "$work/results.json.tmp" "$work/results.json"
note "results at $work/results.json"
printf 'ssh-peers: PASS %d SKIP %d FAIL %d\n' "$pass" "$skip" "$fail"

if [ "$fail" -ne 0 ] || [ "$pass" -lt 8 ] || [ "$skip" -gt 1 ]; then
    note "FAIL lane counts"
    finish 1
fi
finish 0

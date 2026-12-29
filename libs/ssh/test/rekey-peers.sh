#!/bin/sh
# Independent-peer SSH rekey lane.
#
# Starts the pinned OpenSSH and Dropbear images from tests/peers/ssh and
# drives the exported ssh client through both client-initiated and
# peer-initiated rekeys while a command channel stays busy. The client
# never shells out to either peer; only this test harness does.
set -eu

script_dir=$(unset CDPATH; cd "$(dirname "$0")" && pwd)
root=$(unset CDPATH; cd "$script_dir/../../.." && pwd)
cd "$root"

peers_dir="$root/tests/peers/ssh"
work="$root/.work/tmp/ssh-rekey-peers"
keys="$work/keys"
logs="$work/logs"
out="$work/out"

openssh_image=bpoz71-openssh:10.2_p1-r1
dropbear_image=bpoz71-dropbear:2025.88-r1
dropbear_rekey_image=bpoz80-dropbear-rekey:2025.88-r1
openssh_container=bpoz80-rekey-openssh-$$
dropbear_container=bpoz80-rekey-dropbear-$$
dropbear_rekey_container=bpoz80-rekey-dropbear-server-$$

pass=0
fail=0

note() { printf 'ssh-rekey: %s\n' "$1"; }

release() {
    docker rm -f "$openssh_container" "$dropbear_container" "$dropbear_rekey_container" >/dev/null 2>&1 || true
}

finish() {
    status=$1
    signal=${2:-}
    trap - EXIT INT TERM HUP
    release
    if [ -n "$signal" ]; then
        printf 'ssh-rekey: interrupted by %s; containers removed\n' "$signal" >&2
        trap - "$signal"
        kill -s "$signal" "$$"
        return 1
    fi
    exit "$status"
}
trap 'finish "$?"' EXIT
trap 'finish "" INT' INT
trap 'finish "" TERM' TERM
trap 'finish "" HUP' HUP

xsh="${XSH:-xsh}"
if ! command -v "$xsh" >/dev/null 2>&1; then
    note "UNAVAILABLE XSH is not on PATH; set XSH to the Fleet runtime"
    exit 1
fi
if ! command -v docker >/dev/null 2>&1; then
    note "UNAVAILABLE docker is not on PATH"
    exit 1
fi
if ! timeout 60 docker info >/dev/null 2>&1; then
    note "UNAVAILABLE docker daemon is not reachable"
    exit 1
fi

rm -rf "$work"
mkdir -p "$keys" "$logs" "$out"

for image in "$openssh_image" "$dropbear_image"; do
    if docker image inspect "$image" >/dev/null 2>&1; then
        continue
    fi
    case "$image" in
        *openssh*) dockerfile=Dockerfile.openssh ;;
        *) dockerfile=Dockerfile.dropbear ;;
    esac
    note "building pinned $image"
    if ! timeout 600 docker build -f "$peers_dir/$dockerfile" -t "$image" "$peers_dir" > "$logs/build-$image.log" 2>&1; then
        cat "$logs/build-$image.log" >&2
        note "FAIL building $image"
        exit 1
    fi
done

# The pinned Dropbear build fixes its rekey threshold at 1 GiB. This image is
# the same pinned 2025.88 source with KEX_REKEY_DATA lowered so the server
# initiates a rekey inside a short test; the client's own limit stays at 1 GiB.
if ! docker image inspect "$dropbear_rekey_image" >/dev/null 2>&1; then
    note "building pinned Dropbear with a short server rekey limit"
    if ! timeout 600 docker build -f "$script_dir/Dockerfile.dropbear-rekey" \
        -t "$dropbear_rekey_image" "$peers_dir" > "$logs/build-dropbear-rekey.log" 2>&1; then
        cat "$logs/build-dropbear-rekey.log" >&2
        note "FAIL building $dropbear_rekey_image"
        exit 1
    fi
fi

note "building rekey consumer"
if ! timeout 600 ./zig build --build-file libs/ssh/build.zig --prefix "$out" > "$logs/build-consumer.log" 2>&1; then
    cat "$logs/build-consumer.log" >&2
    note "FAIL building consumer"
    exit 1
fi
consumer="$out/bin/rekey-interop-consumer"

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
RekeyLimit 64K none
KexAlgorithms mlkem768x25519-sha256,curve25519-sha256
HostKeyAlgorithms ssh-ed25519
Ciphers chacha20-poly1305@openssh.com,aes256-gcm@openssh.com,aes128-gcm@openssh.com
CONFIG

note "generating pinned Dropbear host keys"
for key in dropbear_host_ed25519 dropbear_rekey_host_ed25519; do
    if ! "$xsh" "$peers_dir/keygen-dropbear.xsh" -- "$dropbear_image" "$keys" "$key" \
        > "$logs/$key-keygen.log" 2>&1; then
        cat "$logs/$key-keygen.log" >&2
        note "FAIL generating $key"
        exit 1
    fi
done

docker rm -f "$openssh_container" "$dropbear_container" "$dropbear_rekey_container" >/dev/null 2>&1 || true
if ! timeout 120 docker run -d --rm --name "$openssh_container" -p 127.0.0.1::22 \
    --entrypoint /usr/sbin/sshd \
    -v "$keys:/keys:ro" -v "$keys/sshd_config:/etc/ssh/sshd_config:ro" \
    "$openssh_image" -D -e -f /etc/ssh/sshd_config > "$logs/openssh-start.log" 2>&1; then
    cat "$logs/openssh-start.log" >&2
    note "FAIL starting OpenSSH peer"
    exit 1
fi
if ! timeout 120 docker run -d --rm --name "$dropbear_container" -p 127.0.0.1::22 \
    -v "$keys:/keys:ro" "$dropbear_image" > "$logs/dropbear-start.log" 2>&1; then
    cat "$logs/dropbear-start.log" >&2
    note "FAIL starting Dropbear peer"
    exit 1
fi
if ! timeout 120 docker run -d --rm --name "$dropbear_rekey_container" -p 127.0.0.1::22 \
    -v "$keys:/keys:ro" "$dropbear_rekey_image" dropbear_rekey_host_ed25519 \
    > "$logs/dropbear-rekey-start.log" 2>&1; then
    cat "$logs/dropbear-rekey-start.log" >&2
    note "FAIL starting short-rekey Dropbear peer"
    exit 1
fi

peer_port() {
    docker port "$1" 22/tcp | awk -F: 'NF > 0 { print $NF; exit }'
}
openssh_port=$(peer_port "$openssh_container")
dropbear_port=$(peer_port "$dropbear_container")
dropbear_rekey_port=$(peer_port "$dropbear_rekey_container")
if [ -z "$openssh_port" ] || [ -z "$dropbear_port" ] || [ -z "$dropbear_rekey_port" ]; then
    note "FAIL reading peer ports"
    exit 1
fi

run_case() {
    label=$1
    port=$2
    host_key=$3
    mode=$4
    log="$logs/$label-$mode.log"
    code=0
    timeout 180 "$consumer" run-peer "$label" 127.0.0.1 "$port" root \
        "$keys/user_ed25519" "$host_key" "$mode" > "$log" 2>&1 || code=$?
    if [ "$code" -ne 0 ] || ! grep -Fqx "ssh-rekey: $label $mode: PASS" "$log"; then
        cat "$log" >&2
        note "FAIL $label/$mode"
        fail=$((fail + 1))
        return 0
    fi
    cat "$log"
    pass=$((pass + 1))
}

run_case openssh "$openssh_port" "$keys/host_ed25519.pub" client
run_case openssh "$openssh_port" "$keys/host_ed25519.pub" peer
run_case dropbear "$dropbear_port" "$keys/dropbear_host_ed25519.pub" client
run_case dropbear-rekey "$dropbear_rekey_port" "$keys/dropbear_rekey_host_ed25519.pub" peer

printf 'ssh-rekey: PASS %d FAIL %d\n' "$pass" "$fail"
if [ "$fail" -ne 0 ] || [ "$pass" -ne 4 ]; then
    exit 1
fi

#!/bin/sh
# Loopback HTTPS servers for the HTTP/2 net witness ids, after the
# LocalHttpsHttp2Server and LocalHttpsHttp2CancellationServer fixtures of
# tests/runtime/modules.rs at XSH 2c92eebef. Both offer only h2 through ALPN.
# Exports XSH_NET_TEST_H2_URL, XSH_NET_TEST_H2_CANCEL_URL and XSH_NET_TEST_CA,
# then runs COMMAND. Nothing listens beyond 127.0.0.1.
set -eu

script_dir=$(unset CDPATH; cd "$(dirname "$0")" && pwd)
root=$(unset CDPATH; cd "$script_dir/.." && pwd)
[ "${1:-}" = exec ] && [ $# -ge 2 ] || { echo "usage: $0 exec COMMAND [ARG...]" >&2; exit 2; }
shift

python=${PYTHON3:-python3}
work="$root/.work/tmp"
mkdir -p "$work"
scratch=$(mktemp -d "$work/h2-fixture.XXXXXX")
pids=""
cleanup() {
  for pid in $pids; do kill "$pid" 2>/dev/null || true; done
  for pid in $pids; do wait "$pid" 2>/dev/null || true; done
  pids=""
  rm -rf "$scratch"
}
trap cleanup EXIT
trap 'cleanup; trap - INT; kill -s INT "$$"' INT
trap 'cleanup; trap - TERM; kill -s TERM "$$"' TERM

openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj '/CN=XSH Local Test CA' \
  -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign \
  -keyout "$scratch/ca.key" -out "$scratch/ca.pem" 2>"$scratch/openssl.log"
openssl req -newkey rsa:2048 -nodes -subj '/CN=127.0.0.1' \
  -keyout "$scratch/server.key" -out "$scratch/server.csr" 2>>"$scratch/openssl.log"
printf 'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\nsubjectAltName=IP:127.0.0.1,DNS:localhost\n' > "$scratch/server.ext"
openssl x509 -req -in "$scratch/server.csr" -CA "$scratch/ca.pem" -CAkey "$scratch/ca.key" \
  -CAserial "$scratch/ca.srl" -CAcreateserial -days 2 -extfile "$scratch/server.ext" -out "$scratch/server.pem" 2>>"$scratch/openssl.log"

serve() {
  port_file="$scratch/$1.port"
  H2_FIXTURE_IDLE=3600 "$python" -I "$script_dir/zxsh-h2-fixture.py" "$1" "$port_file" \
    "$scratch/server.pem" "$scratch/server.key" >"$scratch/$1.log" 2>&1 &
  pid=$!
  pids="$pids $pid"
  tries=0
  until [ -s "$port_file" ]; do
    if ! kill -0 "$pid" 2>/dev/null; then cat "$scratch/$1.log" >&2; echo "h2 fixture $1 exited" >&2; exit 1; fi
    tries=$((tries + 1))
    [ $tries -lt 100 ] || { echo "h2 fixture $1 did not start" >&2; exit 1; }
    sleep 0.1
  done
  eval "$2=https://127.0.0.1:$(cat "$port_file")"
}

serve h2 XSH_NET_TEST_H2_URL
serve cancel XSH_NET_TEST_H2_CANCEL_URL
XSH_NET_TEST_CA="$scratch/ca.pem"
export XSH_NET_TEST_H2_URL XSH_NET_TEST_H2_CANCEL_URL XSH_NET_TEST_CA
"$@"

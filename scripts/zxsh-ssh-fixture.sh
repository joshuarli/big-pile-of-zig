#!/bin/sh
# Two loopback OpenSSH servers for the SSH witness ids, run as the current
# user. Exports the XINFRA_FIXTURE_* variables that the reference fixture
# (crates/oxish-client/fixture/ssh-fixture.sh at XSH 2c92eebef) exports from
# its containers, then runs COMMAND. Nothing listens beyond 127.0.0.1.
# Remote commands run under /bin/sh, as in those containers, whatever the
# user's login shell: a test reads $PPID as the sshd session process.
set -eu

script_dir=$(unset CDPATH; cd "$(dirname "$0")" && pwd)
root=$(unset CDPATH; cd "$script_dir/.." && pwd)
[ "${1:-}" = exec ] && [ $# -ge 2 ] || { echo "usage: $0 exec COMMAND [ARG...]" >&2; exit 2; }
shift

sshd=${SSHD:-/usr/sbin/sshd}
work="$root/.work/tmp"
mkdir -p "$work"
scratch=$(mktemp -d "$work/ssh-fixture.XXXXXX")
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

user=$(id -un)
ssh-keygen -q -t ed25519 -N '' -C xsh-ssh-fixture -f "$scratch/key"
passphrase=fixture-passphrase
ssh-keygen -q -t ed25519 -N "$passphrase" -C xsh-ssh-fixture-agent -f "$scratch/agent-key"
cat "$scratch/key.pub" "$scratch/agent-key.pub" > "$scratch/authorized"
cat > "$scratch/posix-shell" <<'EOF'
#!/bin/sh
if [ "${SSH_ORIGINAL_COMMAND+set}" = set ]; then
  exec /bin/sh -c "$SSH_ORIGINAL_COMMAND"
fi
exec /bin/sh
EOF
chmod 755 "$scratch/posix-shell"

next_port=$((20000 + $$ % 20000))

listen() {
  dir=$2
  port=$3
  cat > "$dir/sshd_config" <<EOF
ListenAddress 127.0.0.1:$port
HostKey $dir/host
AuthorizedKeysFile $scratch/authorized
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
AllowUsers $user
UsePAM no
StrictModes no
PerSourcePenalties no
MaxStartups 500:30:1000
PidFile none
LogLevel VERBOSE
RekeyLimit 1M
AcceptEnv LANG LC_*
ForceCommand exec $scratch/posix-shell
EOF
  "$sshd" -D -e -f "$dir/sshd_config" 2> "$dir/log" &
  pid=$!
  pids="$pids $pid"
  tries=0
  until nc -z 127.0.0.1 "$port" 2>/dev/null; do
    if ! kill -0 "$pid" 2>/dev/null; then
      if grep -q 'Address already in use' "$dir/log"; then return 1; fi
      cat "$dir/log" >&2
      echo "sshd for $1 exited" >&2
      exit 1
    fi
    tries=$((tries + 1))
    [ $tries -lt 100 ] || { cat "$dir/log" >&2; echo "sshd for $1 did not start" >&2; exit 1; }
    sleep 0.1
  done
}

start() {
  suffix=$1
  dir="$scratch/$suffix"
  mkdir -p "$dir"
  ssh-keygen -q -t ed25519 -N '' -C "xsh-ssh-fixture-$suffix" -f "$dir/host"
  attempts=0
  while :; do
    attempts=$((attempts + 1))
    [ $attempts -le 50 ] || { echo "no free loopback port for sshd $suffix" >&2; exit 1; }
    port=$next_port
    next_port=$((next_port + 1))
    if nc -z 127.0.0.1 "$port" 2>/dev/null; then continue; fi
    if listen "$suffix" "$dir" "$port"; then break; fi
  done
  pub=$(cut -d' ' -f1-2 "$dir/host.pub")
  listing=$(ssh-keygen -lf "$dir/host.pub")
  fingerprint=${listing#* }
  fingerprint=${fingerprint%% *}
  eval "XINFRA_FIXTURE_${suffix}_HOST=127.0.0.1"
  eval "XINFRA_FIXTURE_${suffix}_PORT=$port"
  eval "XINFRA_FIXTURE_${suffix}_HOST_KEY=$fingerprint"
  eval "XINFRA_FIXTURE_${suffix}_HOST_KEY_PUB=\$pub"
  export "XINFRA_FIXTURE_${suffix}_HOST" "XINFRA_FIXTURE_${suffix}_PORT" \
    "XINFRA_FIXTURE_${suffix}_HOST_KEY" "XINFRA_FIXTURE_${suffix}_HOST_KEY_PUB"
}

start A
start B
XINFRA_FIXTURE_USER=$user
XINFRA_FIXTURE_KEY="$scratch/key"
XINFRA_FIXTURE_AGENT_KEY="$scratch/agent-key"
XINFRA_FIXTURE_AGENT_PASSPHRASE=$passphrase
export XINFRA_FIXTURE_USER XINFRA_FIXTURE_KEY XINFRA_FIXTURE_AGENT_KEY XINFRA_FIXTURE_AGENT_PASSPHRASE
"$@"

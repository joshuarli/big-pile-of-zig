#!/bin/bash
# One isolated native host evidence run; no new dependencies, caps, or host peers.
set -euo pipefail
candidate=$1
diag=$2
out=$3
mkdir -p "$out"
scratch=$(mktemp -d "$RUNNER_TEMP/bpoz340.XXXXXX")
chmod 700 "$scratch"
keys=$scratch/keys
mkdir -m 700 "$keys"
peer=
cleanup() {
  if [ -n "$peer" ]; then docker rm -f "$peer" >/dev/null 2>&1 || true; fi
  rm -rf "$scratch"
}
trap cleanup EXIT
cd "$candidate"
test "$(git rev-parse HEAD)" = 344ae5366323be9289794e86c7a4d0e6cd92a680
test "$(git hash-object tests/peers/ssh/src/main.zig)" = e9cc23a9148d29d835ff5447698f3683fe0ddf7e
test "$(git hash-object tests/peers/ssh/Dockerfile.dropbear)" = eb7cd556f72282111b977f428c6d60abbc1f3c06
test "$(git hash-object tests/peers/ssh/entry-dropbear.sh)" = ef410d946a8241706436834bcb7eb88a8802d1c1
test "$(uname -m)" = x86_64
test "$(id -u)" != 0
test -z "$(git status --porcelain)"
{
  git rev-parse HEAD 'HEAD^{tree}'
  git hash-object tests/peers/ssh/{src/main.zig,Dockerfile.dropbear,entry-dropbear.sh}
  uname -sm
  id -u
} >"$out/identity.txt"
sha256sum "$diag/trace-child.c" >"$out/tracer-source.sha256"

# Use the exact unmodified regular peer Dockerfile, then bind the installed
# daemon bytes to the locked APK (not just apk's version string).
apk=$scratch/dropbear.apk
curl -fsSL --max-time 60 -o "$apk" https://mirror.17166969.xyz/current/alpine/v3.24/main/x86_64/dropbear-2026.91-r0.apk
echo "cba11fe37aa85d7259ae44d494544e869bb58879e35124d0ba33b32c3b1201d7  $apk" | sha256sum --check
image=bpoz340-stock:$GITHUB_RUN_ID
timeout 600 docker build --quiet --platform linux/amd64 -t "$image" -f tests/peers/ssh/Dockerfile.dropbear tests/peers/ssh >"$out/image-build.log"
image_id=$(docker image inspect "$image" --format '{{.Id}}')
test "$(docker image inspect "$image_id" --format '{{.Architecture}}')" = amd64
printf '%s\n' "$image_id" >"$out/image-id.txt"
docker run --rm --platform linux/amd64 --entrypoint /bin/sh "$image_id" -ec '
  test "$(uname -m)" = x86_64
  exe=$(readlink -f /usr/sbin/dropbear)
  printf "%s\n" "$exe"
  sha256sum "$exe" | cut -d" " -f1
' > "$out/installed-daemon.txt"
python3 - "$apk" "$out/installed-daemon.txt" "$out/apk-daemon.json" <<'PY'
from pathlib import Path
import hashlib,json,sys,tarfile
p=Path(sys.argv[1])
name,digest=Path(sys.argv[2]).read_text().splitlines()
assert name.startswith('/usr/') and len(digest)==64
with tarfile.open(p,mode='r:gz',ignore_zeros=True) as t:
    entries=[m for m in t if m.isfile() and '/'+m.name.lstrip('./')==name]
    assert len(entries)==1,entries
    binary=t.extractfile(entries[0]).read()
    assert hashlib.sha256(binary).hexdigest()==digest
Path(sys.argv[3]).write_text(json.dumps({'apk_sha256':hashlib.sha256(p.read_bytes()).hexdigest(),'binary_path':name,'binary_sha256':digest,'binary_bytes':len(binary)},indent=2)+'\n')
PY

# Static diagnostic binary, unchanged original native consumer.
timeout 300 ./zig cc -target x86_64-linux-musl -static -O2 -Wall -Wextra -Werror "$diag/trace-child.c" -o "$scratch/trace-child" >"$out/tracer-build.log" 2>&1
sha256sum "$scratch/trace-child" >"$out/tracer.sha256"
timeout 600 ./zig build --build-file tests/peers/ssh/build.zig -Dtarget=x86_64-linux-musl --prefix "$scratch/orig" >"$out/consumer-build.log" 2>&1
original=$scratch/orig/bin/ssh-peer-consumer
sha256sum "$original" >"$out/original-consumer.sha256"
# Existing pinned fixture's owner/mode contract, only private generated keys.
docker run --rm --platform linux/amd64 --user "$(id -u):$(id -g)" --entrypoint dropbearkey -v "$keys:/keys" "$image_id" -t ed25519 -f /keys/dropbear_host_ed25519 >"$scratch/keygen.log" 2>&1
for key in dropbear_host_ed25519 dropbear_host_ed25519.pub; do
  test "$(stat -c '%u:%a' "$keys/$key")" = "$(id -u):600"
  test -s "$keys/$key"; test -r "$keys/$key"
done
ssh-keygen -q -t ed25519 -N '' -f "$keys/user"
cp "$keys/user.pub" "$keys/authorized_keys"

sanitize() { sed -E 's/SHA256:[A-Za-z0-9+\/=]+/[fingerprint]/g; s/ssh-ed25519 [A-Za-z0-9+\/=]+/[public key]/g'; }
start_peer() {
  arm=$1
  peer=bpoz340-$GITHUB_RUN_ID-$arm
  if [ "$arm" = natural ]; then
    docker run -d --name "$peer" --platform linux/amd64 -p 127.0.0.1::22 -v "$keys:/keys:ro" "$image_id" > /dev/null
  else
    docker run -d --name "$peer" --platform linux/amd64 -p 127.0.0.1::22 -v "$keys:/keys:ro" \
      -v "$scratch/trace-child:/trace-child:ro" --entrypoint /trace-child "$image_id" "$arm" /usr/local/bin/entry.sh > /dev/null
  fi
  test "$(docker inspect --format '{{.Image}}' "$peer")" = "$image_id"
  # Fail closed; default Docker policy only (no added ptrace capability,
  # unconfined seccomp, PID sharing, privileged or attachment).
  test "$(docker inspect --format '{{.HostConfig.Privileged}}' "$peer")" = false
  case "$(docker inspect --format '{{json .HostConfig.CapAdd}}' "$peer")" in null|'[]') ;; *) exit 2;; esac
  case "$(docker inspect --format '{{json .HostConfig.SecurityOpt}}' "$peer")" in null|'[]') ;; *) exit 2;; esac
  test "$(docker inspect --format '{{.HostConfig.PidMode}}' "$peer")" != host
  local port
  port=$(docker port "$peer" 22/tcp | awk -F: 'NF>0 {print $NF; exit}')
  test -n "$port"
  PORT=$port
}
run_arm() {
  arm=$1
  label=$2
  executable=$3
  start_peer "$arm"
  if [ "$arm" != natural ]; then
    local ready=false
    for n in {1..10}; do
      if docker logs "$peer" 2>&1 | grep -q '^trace-start '; then ready=true; break; fi
      if [ "$(docker inspect --format '{{.State.Running}}' "$peer")" != true ]; then break; fi
      sleep 0.2
    done
    if [ "$ready" != true ]; then
      docker logs "$peer" 2>&1 | sanitize > "$out/$arm-trace.log"
      echo "HOLD: default-policy own-child tracing unavailable" >&2
      exit 2
    fi
  fi
  local status=0
  timeout 90 "$executable" run-peer "$label" 127.0.0.1 "$PORT" root "$keys/user" "$keys/dropbear_host_ed25519.pub" cancel \
    > "$scratch/$arm.log" 2>&1 || status=$?
  sanitize <"$scratch/$arm.log" >"$out/$arm-consumer.log"
  printf '%s\n' "$status" >"$out/$arm-status.txt"
  docker logs "$peer" 2>&1 | sanitize > "$out/$arm-trace.log"
  if grep -q '^trace-hold:' "$out/$arm-trace.log"; then
    echo "HOLD: trace error; not retrying" >&2
    exit 2
  fi
  if [ "$arm" = gate ]; then
    local pid
    pid=$(sed -n 's/^command-child pid=\([0-9][0-9]*\) .*/\1/p' "$out/gate-trace.log")
    if [[ "$pid" =~ ^[0-9]+$ ]]; then
      # Read only the exact disposable descendant, if still visible.
      docker exec "$peer" sh -c 'cat "/proc/$1/stat"' _ "$pid" > "$out/gate-command-stat.txt" 2>/dev/null || true
    fi
  fi
  docker rm -f "$peer" >/dev/null
  peer=
}
run_arm natural dropbear "$original"
run_arm gate dropbear "$original"

# Distinct post-RxData diagnostic only, previous exact readiness delta.
python3 - <<'PY'
from pathlib import Path
p=Path("tests/peers/ssh/src/main.zig");s=p.read_text()
edits=[
("    expected_host_blob: ?[]const u8,\n", "    expected_host_blob: ?[]const u8,\n    wait_for_first_data: bool,\n"),
("    cancel_sent: bool = false,\n", "    cancel_sent: bool = false,\n    saw_cancel_data: bool = false,\n"),
("            .RxData => |data| {\n", "            .RxData => |data| {\n                if (self.config.scenario == .cancel and data.data.len != 0) self.saw_cancel_data = true;\n"),
("        const status = self.client.session.channelRequestStatus(self.channel.?) orelse return;\n", "        if (self.config.wait_for_first_data and !self.saw_cancel_data) return;\n        const status = self.client.session.channelRequestStatus(self.channel.?) orelse return;\n"),
('            if (self.cancel_sent) try self.client.sendChannelSignal(self.channel.?, "TERM");','            if (self.cancel_sent) {\n                if (self.config.wait_for_first_data) std.debug.print("ssh-peers: readiness control observed RxData before original TERM\\n", .{});\n                try self.client.sendChannelSignal(self.channel.?, "TERM");\n            }'),
("        .expected_host_blob = expected,\n",'        .expected_host_blob = expected,\n        .wait_for_first_data = std.mem.eql(u8, argv[2], "dropbear-ready"),\n'),
]
for a,b in edits:
    assert s.count(a)==1,a
    s=s.replace(a,b)
p.write_text(s)
PY
git diff -- tests/peers/ssh/src/main.zig > "$out/readiness.patch"
timeout 600 ./zig build --build-file tests/peers/ssh/build.zig -Dtarget=x86_64-linux-musl --prefix "$scratch/ready" >"$out/ready-build.log" 2>&1
git restore -- tests/peers/ssh/src/main.zig
test "$(git hash-object tests/peers/ssh/src/main.zig)" = e9cc23a9148d29d835ff5447698f3683fe0ddf7e
sha256sum "$scratch/ready/bin/ssh-peer-consumer" > "$out/ready-consumer.sha256"
run_arm observe dropbear-ready "$scratch/ready/bin/ssh-peer-consumer"

python3 "$diag/check-witness.py" "$out"

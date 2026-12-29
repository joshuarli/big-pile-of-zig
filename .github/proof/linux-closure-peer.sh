#!/bin/bash
set -euo pipefail
phase=$1
test "$(uname -m)" = x86_64
test "$(id -u)" != 0
test "$(git rev-parse HEAD)" = "$SOURCE_SHA"
test "$(git rev-parse 'HEAD^{tree}')" = b55e8c6a1d47c12d2fe6daa83503dd54bc0b107d
test -z "$(git status --porcelain)"
mkdir -p "$RESULT_DIR"
case "$phase" in
sparse)
  printf '%s  %s\n' 20858a3d8345effa6fc5eb0895411a80e71ca87616ef9970d92b76fa4387a4c1 \
    tests/xsh-contract/rootfs/metadata-sparse-copy-linux/expected.zon | sha256sum -c -
  {
    uname -smr
    git rev-parse HEAD 'HEAD^{tree}'
    ./zig env
    stat -f -c '%T' .
  } > "$RESULT_DIR/sparse-envelope.txt"
  status=0
  ./zig build test-xsh-contract test-unit -Dmodule=rootfs -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe -j2 --summary all \
    > "$RESULT_DIR/sparse.log" 2>&1 || status=$?
  printf '%s\n' "$status" > "$RESULT_DIR/sparse-exit.txt"
  cat "$RESULT_DIR/sparse.log"
  test "$status" = 0
  grep -E '^xsh-contract: case rootfs/metadata-sparse-copy-linux source gap [0-9]+[.][.][0-9]+$' "$RESULT_DIR/sparse.log"
  grep -Fx 'xsh-contract: case rootfs/metadata-sparse-copy-linux passed' "$RESULT_DIR/sparse.log"
  grep -Fx 'xsh-contract: case rootfs/metadata-sparse-copy skipped-target' "$RESULT_DIR/sparse.log"
  ;;
peer)
  mkdir -p "$RUNNER_TEMP/peer-tools" "$RESULT_DIR/peer" "$RESULT_DIR/rekey"
  docker info >/dev/null
  test "$(docker image inspect "$IMAGE_ID" --format '{{.Architecture}}')" = amd64
  tools_container=$(docker create "$IMAGE_ID")
  trap 'docker rm -f "$tools_container" >/dev/null 2>&1 || true' EXIT
  docker cp "$tools_container:/usr/bin/jaq" "$RUNNER_TEMP/peer-tools/jaq"
  docker rm "$tools_container" >/dev/null
  trap - EXIT
  export PATH="$RUNNER_TEMP/peer-tools:$PATH"
  export XSH="$GITHUB_WORKSPACE/policy/fleet/xsh"
  "$XSH" --version > "$RESULT_DIR/peer/xsh-version.txt"
  grep -F 09482c73153eccec520994b47082c0489a7b83e7 "$RESULT_DIR/peer/xsh-version.txt"
  sha256sum \
    scripts/verify-ssh-peers.sh libs/ssh/test/rekey-peers.sh \
    tests/peers/ssh/keygen-dropbear.xsh tests/peers/ssh/entry-dropbear.sh \
    tests/peers/ssh/Dockerfile.openssh tests/peers/ssh/Dockerfile.dropbear \
    libs/ssh/test/Dockerfile.dropbear-rekey tests/peers/ssh/src/main.zig \
    > "$RESULT_DIR/peer/source.sha256"
  sanitize() { sed -E 's/SHA256:[A-Za-z0-9+\/=]+/[fingerprint]/g; s/ssh-ed25519 [A-Za-z0-9+\/=]+/[public key]/g'; }
  peer_status=0
  ./scripts/verify-ssh-peers.sh 2>&1 | sanitize | tee "$RESULT_DIR/peer/console.log" || peer_status=$?
  printf '%s\n' "$peer_status" > "$RESULT_DIR/peer/exit-code.txt"
  test -f .work/tmp/ssh-peers/results.json
  cp .work/tmp/ssh-peers/results.json "$RESULT_DIR/peer/results.json"
  test "$peer_status" = 0
  python3 - "$RESULT_DIR/peer/results.json" <<'PY'
import json, sys
from pathlib import Path
record=json.loads(Path(sys.argv[1]).read_text())
cases=record["cases"]
expected={("openssh", s) for s in ("handshake","host-key-reject","exec","cancel")}
expected|={("dropbear", s) for s in ("handshake","host-key-reject","exec","cancel")}
expected.add(("malformed","kexinit-reject"))
assert len(cases)==9 and {(r["peer"],r["scenario"]) for r in cases}==expected
for row in cases:
    skip=(row["peer"],row["scenario"])==("dropbear","cancel")
    assert row["exit_code"]==0 and (row["status"]=="passed" or (skip and row["status"]=="skipped")),row
assert record["fail"]==0 and record["pass"] in (8,9) and record["pass"]+record["skip"]==9
PY
  grep '^dropbear-keygen: .*verified$' .work/tmp/ssh-peers/logs/dropbear-keygen.log > "$RESULT_DIR/peer/keygen-metadata.txt"
  test "$(wc -l < "$RESULT_DIR/peer/keygen-metadata.txt")" -eq 2
  db_image_id=$(docker image inspect bpoz71-dropbear:2025.88-r1-minimal --format '{{.Id}}')
  os_image_id=$(docker image inspect bpoz71-openssh:10.2p1-libressl4.2.3-minimal --format '{{.Id}}')
  printf '%s\n' "$db_image_id" > "$RESULT_DIR/peer/dropbear-image-id.txt"
  printf '%s\n' "$os_image_id" > "$RESULT_DIR/peer/openssh-image-id.txt"
  docker tag "$db_image_id" bpoz71-dropbear:2025.88-r1
  docker tag "$os_image_id" bpoz71-openssh:10.2_p1-r1
  dir=$(mktemp -d "$RUNNER_TEMP/bpoz337-controls.XXXXXX")
  chmod 700 "$dir"
  name=bpoz337-key-only-$$
  trap 'docker rm -f "$name" >/dev/null 2>&1 || true; rm -rf "$dir"' EXIT
  mkdir "$dir/new"
  "$XSH" tests/peers/ssh/keygen-dropbear.xsh -- "$db_image_id" "$dir/new" dropbear_host_ed25519 > "$dir/new.log" 2>&1
  test "$(stat -c '%u:%a' "$dir/new/dropbear_host_ed25519.pub")" = "$(id -u):600"
  test -r "$dir/new/dropbear_host_ed25519.pub"
  grep '^dropbear-keygen: .*verified$' "$dir/new.log" > "$RESULT_DIR/peer/key-admission.txt"
ssh-keygen -q -t ed25519 -N '' -f "$dir/new/user"
ssh-keygen -q -t ed25519 -N '' -f "$dir/new/wrong"
cp "$dir/new/user.pub" "$dir/new/authorized_keys"
docker run -d --rm --name "$name" -p 127.0.0.1::22 \
  -v "$dir/new:/keys:ro" "$db_image_id" > /dev/null
test "$(docker inspect --format '{{.Image}}' "$name")" = "$db_image_id"
port=$(docker port "$name" 22/tcp | awk -F: 'NF>0 { print $NF; exit }')
test -n "$port"
awk -v p="$port" '{print "[127.0.0.1]:" p, $1, $2}' "$dir/new/dropbear_host_ed25519.pub" > "$dir/known_hosts"
ssh_opts=(-F /dev/null -o IdentityAgent=none -o IdentitiesOnly=yes -o BatchMode=yes
  -o ConnectTimeout=1 -o StrictHostKeyChecking=yes -o GlobalKnownHostsFile=/dev/null
  -o "UserKnownHostsFile=$dir/known_hosts" -p "$port")
good=1
for ((attempt=0; attempt<20; attempt++)); do
  good=0
  ssh "${ssh_opts[@]}" -o PreferredAuthentications=publickey -i "$dir/new/user" root@127.0.0.1 'printf key-only-ok' > "$dir/good.out" 2> "$dir/good.err" || good=$?
  if [ "$good" = 0 ]; then break; fi
  if ! grep -Fqi 'Connection refused' "$dir/good.err"; then break; fi
  sleep 1
done
test "$good" = 0
test "$(cat "$dir/good.out")" = key-only-ok
printf 'authorized_key=pass\n' >> "$RESULT_DIR/peer/key-admission.txt"
bad=0
ssh "${ssh_opts[@]}" -o PreferredAuthentications=publickey -i "$dir/new/wrong" root@127.0.0.1 'printf unexpected' > "$dir/bad.out" 2> "$dir/bad.err" || bad=$?
test "$bad" = 255
test ! -s "$dir/bad.out"
grep -F 'Permission denied (publickey)' "$dir/bad.err" | sanitize >> "$RESULT_DIR/peer/key-admission.txt"
printf 'wrong_key=refused\n' >> "$RESULT_DIR/peer/key-admission.txt"
password=0
ssh -vv "${ssh_opts[@]}" -o PubkeyAuthentication=no -o PasswordAuthentication=yes -o PreferredAuthentications=password root@127.0.0.1 'printf unexpected' > "$dir/password.out" 2> "$dir/password.err" || password=$?
test "$password" = 255
test ! -s "$dir/password.out"
grep -F 'Authentications that can continue: publickey' "$dir/password.err" > "$RESULT_DIR/peer/password-methods.txt"
if grep -E 'Authentications that can continue: .*password' "$dir/password.err"; then exit 1; fi
printf 'password_method=not_offered\n' >> "$RESULT_DIR/peer/key-admission.txt"

  status=0
  ./zig build --build-file libs/ssh/build.zig test-rekey-peers --summary all 2>&1 |
    sanitize | tee "$RESULT_DIR/rekey/console.log" || status=$?
  printf '%s\n' "$status" > "$RESULT_DIR/rekey/exit-code.txt"
  test "$status" = 0
  grep -Fx 'ssh-rekey: PASS 4 FAIL 0' "$RESULT_DIR/rekey/console.log"
  for key in dropbear_host_ed25519 dropbear_rekey_host_ed25519; do
    grep '^dropbear-keygen: .*verified$' ".work/tmp/ssh-rekey-peers/logs/$key-keygen.log"
  done > "$RESULT_DIR/rekey/keygen-metadata.txt"
  test "$(wc -l < "$RESULT_DIR/rekey/keygen-metadata.txt")" -eq 4
  docker image inspect bpoz80-dropbear-rekey:2025.88-r1 --format '{{.Id}} {{.Architecture}}' \
    > "$RESULT_DIR/rekey/special-image-id.txt"
  grep -E '^sha256:[0-9a-f]{64} amd64$' "$RESULT_DIR/rekey/special-image-id.txt"
  test -z "$(git status --porcelain)"
  ;;
*) exit 2 ;;
esac

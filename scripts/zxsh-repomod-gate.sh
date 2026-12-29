#!/bin/sh
set -eu

if [ "$#" -ne 3 ] || [ -z "$1" ] || [ -z "$2" ]; then
    echo 'usage: sh scripts/zxsh-repomod-gate.sh STUFF_REPO TOOLS ZXSHT' >&2
    exit 2
fi
: "${ZXSH_PARITY_FIXTURE_CONTAINER:?set the pinned Linux fixture container (see docs/commands.md)}"
uid=$(id -u)
gid=$(id -g)
if [ "$uid" -eq 0 ]; then
    echo 'Repomod requires a non-root fixture user' >&2
    exit 2
fi
pin=3bc0b34cddd332c4b0ceaaaa334e0fff2b743068
tools=$(realpath "$2")
runner=$(realpath "$3")
bin=${runner%/*}
for tool in "$tools/ruff" "$tools/ast-grep" "$tools/workflow-lint" "$runner" "$bin/zxsh" "$bin/xsh-test-helper"; do
    if [ ! -f "$tool" ] || [ ! -x "$tool" ]; then
        echo "Repomod needs executable $tool" >&2
        exit 2
    fi
done
if [ ! -d "$tools/cache" ]; then
    echo "Repomod needs the prepared cache at $tools/cache" >&2
    exit 2
fi

root=$(pwd -P)
mkdir -p "$root/.work/tmp"
run=$(mktemp -d "$root/.work/tmp/zxsh-repomod.XXXXXXXX")
cleanup() {
    rm -rf "$run/stuff" "$run/stuff.tar"
}
interrupt() {
    trap - EXIT HUP INT TERM QUIT
    echo 'Repomod interrupted' >&2
    cleanup || echo 'Repomod export cleanup failed' >&2
    kill -s "$1" "$$"
}
trap cleanup EXIT
trap 'interrupt HUP' HUP
trap 'interrupt INT' INT
trap 'interrupt TERM' TERM
trap 'interrupt QUIT' QUIT
echo "Repomod evidence: $run"
mkdir "$run/stuff"
git --no-replace-objects -C "$1" archive --format=tar --output="$run/stuff.tar" "$pin"
tar -xf "$run/stuff.tar" -C "$run/stuff"
rm "$run/stuff.tar"
printf '%s\n' "$pin" >"$run/revision"
sha256sum "$runner" "$bin/zxsh" "$bin/xsh-test-helper" >"$run/binaries.sha256"

status=0
"${DOCKER:-docker}" exec --user "$uid:$gid" --workdir "$run/stuff" \
    --env HOME=/home/compat --env LC_ALL=C --env "SYNC_XSH_CACHE=$tools/cache" \
    --env "PATH=$tools:/opt/laputa/cpython/bin:/usr/local/bin:/usr/bin:/bin" \
    "$ZXSH_PARITY_FIXTURE_CONTAINER" sh -c 'umask 0022; exec "$@"' sh flock "$root/.work/zxsh-parity-fixture.lock" \
    "$runner" test -j 2 --events-jsonl "$run/events.jsonl" xsh/repomod/ \
    >"$run/stdout" 2>"$run/stderr" || status=$?
printf '%s\n' "$status" >"$run/status"
if [ ! -s "$run/events.jsonl" ]; then
    echo "Repomod produced no events (status $status), see $run/stderr" >&2
    exit 1
fi
sh scripts/zxsh-repomod.sh "$status" <"$run/events.jsonl"

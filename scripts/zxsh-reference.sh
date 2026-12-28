#!/bin/sh
# Builds a Rust XSH reference for ZXSH from source and runs its native suite, both in the test image
# that the XSH revision itself pins. CI does this twice and compares (.github/workflows/zxsh-reference.yml),
# so a reference needs no published binaries.
#
# usage: zxsh-reference.sh build REVISION ROOT
#        zxsh-reference.sh run REVISION ROOT NAME
#        zxsh-reference.sh compare FIRST.jsonl SECOND.jsonl
#        zxsh-reference.sh provenance REVISION ROOT NAME
#        zxsh-reference.sh inventory REVISION ROOT NAME
#
# ROOT is an absolute directory outside /tmp, mounted under its own name: ROOT/xsh is the clean checkout at
# REVISION, ROOT/scratch the tests' TMPDIR, ROOT/NAME.jsonl and ROOT/NAME.log what a run leaves.
#
# provenance prints the JSON that reference.json keeps about the build and the run. inventory writes the
# outcomes of ROOT/NAME.jsonl as the inventory of REVISION, and fails if the committed one had other
# outcomes or other binaries. The build is the same byte for byte only below the same ROOT.
set -eu

triple=x86_64-unknown-linux-musl

fail() {
    echo "zxsh-reference: $*" >&2
    exit 2
}

checkout() {
    revision=$1 root=$2
    case $root in /tmp | /tmp/*) fail "ROOT must be outside /tmp" ;; /*) ;; *) fail "ROOT must be absolute" ;; esac
    [ "$(git -C "$root/xsh" rev-parse HEAD)" = "$revision" ] || fail "$root/xsh is not at $revision"
    [ -z "$(git -C "$root/xsh" status --porcelain --untracked-files=no)" ] || fail "$root/xsh has local changes"
    image=$(sed -n 1p "$root/xsh/dev/images.lock")
    recorded=$(sed -n 2p "$root/xsh/dev/images.lock")
    [ "$recorded" = "$(sha256sum "$root/xsh/Dockerfile.test" | cut -d' ' -f1)" ] || fail "$image was built from another Dockerfile.test"
}

command=${1:-}
case $command in
build)
    [ $# = 3 ] || fail "usage: build REVISION ROOT"
    checkout "$2" "$3"
    docker run --rm --init --platform linux/amd64 -v "$root:$root" -w "$root/xsh" -e CARGO_INCREMENTAL=0 "$image" sh -ec "
        git config --global --add safe.directory '$root/xsh'
        cargo build --locked --profile verification --target $triple -p xsh -p xsht --bin xsh --bin xsht --bin xsh-test-helper
        chown -R 1000:1000 '$root'"
    (cd "$root/xsh/target/$triple/verification" && sha256sum xsh xsht xsh-test-helper)
    ;;
run)
    [ $# = 4 ] || fail "usage: run REVISION ROOT NAME"
    checkout "$2" "$3"
    name=$4
    # A default container has IPv6 off. A host without it leaves the cases that need it as failures.
    ipv6=
    if [ -e /proc/net/if_inet6 ]; then ipv6="--sysctl net.ipv6.conf.all.disable_ipv6=0 --sysctl net.ipv6.conf.default.disable_ipv6=0"; fi
    # Docker's AppArmor profile, on a host that has AppArmor, refuses a path beyond PATH_MAX that the kernel
    # takes, which four cases walk. The seccomp profile stays.
    # openssl is the one fixture tool that the image leaves out.
    # shellcheck disable=SC2086
    docker run --rm --init --platform linux/amd64 -v "$root:$root" -w "$root/xsh" $ipv6 --security-opt apparmor=unconfined \
        "$image" sh -ec "
        apk add --no-cache openssl=3.5.10-r0 >/dev/null
        mkdir -p '$root/scratch'
        chown -R 1000:1000 '$root'
        exec setpriv --reuid 1000 --regid 1000 --groups 1000 env HOME=/home/compat USER=compat LOGNAME=compat TMPDIR='$root/scratch' \
            sh -c 'umask 0022; ./target/$triple/verification/xsht test --events-jsonl $root/$name.jsonl >$root/$name.log 2>&1 || echo \"suite exit \$?\"'"
    tail -n 1 "$root/$name.log"
    ;;
compare)
    [ $# = 3 ] || fail "usage: compare FIRST.jsonl SECOND.jsonl"
    exec python3 -I "$(dirname "$0")/zxsh-inventory.py" --compare-events "$2" "$3"
    ;;
provenance)
    [ $# = 4 ] || fail "usage: provenance REVISION ROOT NAME"
    checkout "$2" "$3"
    docker run --rm --init --platform linux/amd64 -v "$root:$root:ro" -w "$root/xsh" "$image" sh -ec '
        printf "%s\n" "$(rustc --version)" "$(rustc -vV | sed -n "s/^commit-hash: //p")" "$(cargo --version)" \
            "$(rustc -vV | sed -n "s/^LLVM version: //p")" "Alpine Linux $(cat /etc/alpine-release)" \
            "$(apk list -I musl 2>/dev/null | sed -n "s/^musl-\([0-9][^ ]*\) .*/\1/p")"' |
        python3 -I -c '
import datetime, hashlib, json, pathlib, sys
rustc, commit, cargo, llvm, system, musl = sys.stdin.read().splitlines()
revision, root, name, image, triple = sys.argv[1:]
digest = lambda path: hashlib.sha256(pathlib.Path(root, "xsh", path).read_bytes()).hexdigest()
day = datetime.datetime.fromtimestamp(pathlib.Path(root, f"{name}.jsonl").stat().st_mtime, datetime.timezone.utc).date()
print(json.dumps({
    "revision": revision,
    "build": {
        "cargo_lock_sha256": digest("Cargo.lock"), "dockerfile": "Dockerfile.test", "dockerfile_sha256": digest("Dockerfile.test"),
        "command": f"cargo build --locked --profile verification --target {triple} -p xsh -p xsht --bin xsh --bin xsht --bin xsh-test-helper",
        "container_image": image, "container_platform": "linux/amd64", "date": str(day), "environment": {"CARGO_INCREMENTAL": "0"},
        "profile": "verification", "script": "scripts/zxsh-reference.sh build", "directory": f"{root}/xsh",
        "source": f"clean detached git checkout at {revision}", "target": triple},
    "environment": {
        "container_user": "compat (uid 1000, gid 1000)", "libc": f"musl {musl}", "os": system, "umask": "0022",
        "native_run": {
            "command": f"TMPDIR={root}/scratch ./target/{triple}/verification/xsht test --events-jsonl EVENTS",
            "cwd": "repository root", "home": "/home/compat", "script": "scripts/zxsh-reference.sh run", "tmpdir": f"{root}/scratch",
            "security_options": ["apparmor=unconfined"], "umask": "0022", "user": "compat (uid 1000, gid 1000, groups 1000)"}},
    "toolchain": {"cargo": cargo, "host": triple, "linker": "rust-lld", "llvm": llvm, "rustc": rustc, "rustc_commit": commit},
}, indent=2, sort_keys=True))' "$revision" "$root" "$4" "$image" "$triple"
    ;;
inventory)
    [ $# = 4 ] || fail "usage: inventory REVISION ROOT NAME"
    checkout "$2" "$3"
    name=$4
    tool=$(dirname "$0")/zxsh-inventory.py
    written=$(dirname "$0")/../apps/zxsh/compat/inventory/linux-x86-64-musl/$revision
    before=$(mktemp -d)
    if [ -d "$written" ]; then cp "$written/tests.tsv" "$written/reference.json" "$before"; else touch "$before/tests.tsv"; echo '{}' >"$before/reference.json"; fi
    "$0" provenance "$revision" "$root" "$name" >"$before/provenance.json"
    python3 -I "$tool" --target "$revision" --xsht "$root/xsh/target/$triple/verification/xsht" \
        --linux-events "$root/$name.jsonl" --reference-provenance "$before/provenance.json"
    cat "$written/reference.json"
    # The events of two runs never have the same hash, because they hold times.
    python3 -I -c '
import json, sys
one, other = (json.load(open(path, encoding="utf-8")) for path in sys.argv[1:])
keys = [key for key in ("xsh_sha256", "xsht_sha256", "xsh_test_helper_sha256") if one.get(key) != other[key]]
for key in keys: print(f"zxsh-reference: committed {key} {one.get(key)}, here {other[key]}")
sys.exit(bool(keys))' "$before/reference.json" "$written/reference.json" || binaries=differ
    diff -U0 "$before/tests.tsv" "$written/tests.tsv" || fail "the committed inventory has other outcomes"
    [ -z "${binaries:-}" ] || fail "the committed inventory is of other binaries"
    ;;
*) fail "usage: build | run | compare | provenance | inventory" ;;
esac

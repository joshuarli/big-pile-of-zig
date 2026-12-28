#!/usr/bin/env bash
set -euo pipefail
phase=$1
shift
test "$#" -eq 5
driver=$(realpath "$1")
source=$(realpath "$2")
probe=$(realpath "$3")
reference=$(realpath "$4")
out=$5
mkdir -p "$out"
out=$(realpath "$out")
pin=b29303014216eda9e3ec3625f37d1b89d9003c34
revision=8dbf435a7395f410bd80535aa3b8144b60ff22da
source_tree=6cbf2fb53e5944a5047bc7dd11f5e8c81dfe6887
reference_tree=0bc50ffddcef2dda4f770373a394a0fd36e72438
reference_image=oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f
qualification_image=sha256:c3b805353f3a40d00590ae63c377cbc5f8c496361152efd5f93e8429fd4b9255
image_tag=bpoz-linux-qualification:arm64
triple=aarch64-unknown-linux-musl
products="$out/products"
receipts="$out/receipts"
mkdir -p "$receipts"
test "$(uname -s):$(uname -m)" = Linux:aarch64

assert_source() {
    local dir=$1 rev=$2 tree=$3
    test "$(git -C "$dir" rev-parse HEAD)" = "$rev"
    test "$(git -C "$dir" rev-parse HEAD^{tree})" = "$tree"
    test -z "$(git -C "$dir" status --porcelain --untracked-files=all)"
}
assert_source "$source" "$revision" "$source_tree"
assert_source "$probe" e67a4fce1bae6b1270fdfa7c69e404e6d43cabf4 6e75547f355754382e3c38521ae69841353afccd
assert_source "$reference" "$pin" "$reference_tree"
test "$(sed -n 1p "$reference/dev/images.lock")" = "$reference_image"
test "$(sed -n 2p "$reference/dev/images.lock")" = 3d56101fa395572fbdb4a2830a873d4200c7c504037a3bb9c865c01d759da234
printf '%s  %s\n' \
    3d56101fa395572fbdb4a2830a873d4200c7c504037a3bb9c865c01d759da234 "$reference/Dockerfile.test" \
    2c9aed860d734a947acf44a3b0ad9a27e84bc6a579d3e086e058cf92673ff278 "$reference/Cargo.lock" | sha256sum -c -
cat >"$receipts/source-blobs" <<'BLOBS'
5b1d125c106688faec861091af4b16d1de122b05  tests/peers/ssh/Dockerfile.openssh
02bb72e48343a497404894ab023c9c46bc4710a0  tests/gates/linux/probe.py
4b6992ce76708b40b70c545fe9bea4d4c179ad3b  tests/gates/linux/sandbox-exec
13f01ca70279e3ae6590f2edcbdcef86fb6b3a3f  tests/gates/linux/src/main.zig
01f423bbd1c5d8dab1fab137d4ec3211e5f8fca1  tests/gates/linux/container-inner.sh
cbbba941497581c342a826afcb2d6cd5e9ad43c9  scripts/gate-linux.sh
b3691cdd8023c937d65340c28b0bf3b4079c6f89  tests/gates/linux/qualification_image.py
3c11209a6f8f418ca55a851ff4ddcc201dc8e3b1  scripts/verify-linux-container.sh
BLOBS
while read -r blob path; do
    test "$(git -C "$source" hash-object "$path")" = "$blob"
done <"$receipts/source-blobs"
test "$(git -C "$probe" hash-object tests/gates/linux/probe.xsh)" = 455d16efd2167ac1db605a3eced391823e9c47e3
printf '%s  %s\n' 0a6fa2bd11156e1553cbf32e0fa1f07c190f79311ee6880276d4f611411a3297 "$probe/tests/gates/linux/probe.xsh" | sha256sum -c -
test "$(docker image inspect --format '{{.Id}}' "$image_tag")" = "$qualification_image"
test "$(docker image inspect --format '{{.Os}}:{{.Architecture}}' "$image_tag")" = linux:arm64
docker image inspect --format '{{.Id}} {{.Os}} {{.Architecture}} {{.RepoTags}}' "$image_tag" >"$receipts/isolation-image"
printf '%s\n' 'linux-qualification-image-arm64-45e0108b86cb868fb4246bb7d4254ca48715b3a4978bc972c2aec7b2c4a905cf' >"$receipts/cache-key"
uname -a >"$receipts/host"

verify_products() {
    local arm name elf symbols
    for arm in rust zig; do
        for name in xsh xsht xsh-test-helper; do
            if [[ "$arm" == zig ]]; then
                case "$name" in xsh) name=zxsh ;; xsht) name=zxsht ;; esac
            fi
            elf="$receipts/$arm-$name.elf"
            LC_ALL=C readelf -h -l -d "$products/$arm/$name" >"$elf"
            grep -Eq 'Machine:[[:space:]]+AArch64' "$elf"
            if grep -Eq '^[[:space:]]*INTERP[[:space:]]|\(NEEDED\)' "$elf"; then
                echo "not a static ARM64 ELF: $arm/$name" >&2
                return 1
            fi
            if [[ "$name" != xsh-test-helper ]]; then
                symbols="$receipts/$arm-$name.musl-symbols"
                LC_ALL=C nm -j "$products/$arm/$name" | grep -E '^(__init_libc|__libc_start_main_impl)$' >"$symbols"
                grep -Fx __init_libc "$symbols" >/dev/null
                if grep -Fx __libc_start_main_impl "$symbols"; then
                    echo "glibc startup symbol present: $arm/$name" >&2
                    return 1
                fi
            fi
        done
    done
}

case "$phase" in
build)
    test ! -e "$products"
    mkdir -p "$products/rust" "$products/zig"
    # The original source never gains compiler caches. Build the same exact
    # candidate in a separate checkout, using the repository's pinned
    # native ARM64 Zig compiler and graph command.
    candidate=$(mktemp -d "${RUNNER_TEMP:-/tmp}/bpoz331-arm64-build.XXXXXXXX")
    git clone --quiet --shared --no-checkout "$source" "$candidate"
    git -C "$candidate" checkout --quiet --detach "$revision"
    assert_source "$candidate" "$revision" "$source_tree"
    unset ZIG_CANDIDATE_PREFIX ZIG_CANDIDATE_PAYLOAD_SHA256
    cd "$candidate"
    ./zig version | tee "$receipts/zig-version"
    test "$(cat "$receipts/zig-version")" = 0.17.1
    sha256sum toolchain/SHA256SUMS toolchain/zig-0.17.1-aarch64-unknown-linux-musl.tar.xz >"$receipts/zig-toolchain.sha256"
    printf '%s\n' "./zig build zxsh-build -Dzxsh-native-tests=true -Dtarget=aarch64-linux-musl -Doptimize=ReleaseSafe -Dzxsh-source-revision=$revision" >"$receipts/zig-command"
    ./zig build zxsh-build -Dzxsh-native-tests=true -Dtarget=aarch64-linux-musl -Doptimize=ReleaseSafe "-Dzxsh-source-revision=$revision" 2>&1 | tee "$receipts/zig-build.log"
    for name in zxsh zxsht xsh-test-helper; do install -m755 "zig-out/bin/$name" "$products/zig/$name"; done
    assert_source "$candidate" "$revision" "$source_tree"
    # Same source's actual locked native Rust test image, not a release
    # binary or the previous x86 source artifact. A native ARM64 source
    # build only; no ARM native outcome inventory is claimed.
    docker pull --platform linux/arm64 "$reference_image"
    test "$(docker image inspect --format '{{.Os}}:{{.Architecture}}' "$reference_image")" = linux:arm64
    docker image inspect --format '{{.Id}} {{.Os}} {{.Architecture}} {{.RepoDigests}}' "$reference_image" >"$receipts/reference-image"
    printf '%s\n' "cargo build --locked --profile verification --target $triple -p xsh -p xsht --bin xsh --bin xsht --bin xsh-test-helper" >"$receipts/rust-command"
    docker run --rm --init --platform linux/arm64 -v "$reference:$reference" -w "$reference" \
        -e CARGO_INCREMENTAL=0 "$reference_image" sh -ec '
            test "$(uname -s):$(uname -m)" = Linux:aarch64
            git config --global --add safe.directory "$1"
            rustc -vV; cargo --version
            test "$(rustc -vV | sed -n "s/^host: //p")" = aarch64-unknown-linux-musl
            test "$(rustc -vV | sed -n "s/^commit-hash: //p")" = 5b7b37aefcb5b2fba3c2392bc9065b9e4602d494
            cargo build --locked --profile verification --target aarch64-unknown-linux-musl -p xsh -p xsht --bin xsh --bin xsht --bin xsh-test-helper
            chown -R "$2:$3" "$1"
        ' sh "$reference" "$(id -u)" "$(id -g)" 2>&1 | tee "$receipts/rust-build.log"
    for name in xsh xsht xsh-test-helper; do install -m755 "$reference/target/$triple/verification/$name" "$products/rust/$name"; done
    assert_source "$reference" "$pin" "$reference_tree"
    verify_products
    (cd "$products"; sha256sum rust/* zig/*) >"$receipts/products.sha256"
    "$products/zig/zxsh" --version | tee "$receipts/zxsh-version"
    grep -F "$revision" "$receipts/zxsh-version" >/dev/null
    "$products/rust/xsh" --version >"$receipts/xsh-version"
    jq -n --arg revision "$revision" --arg tree "$source_tree" --arg reference "$pin" --arg reference_tree "$reference_tree" \
        --arg runner "${RUNNER_NAME:?}" --arg run "${GITHUB_RUN_ID:?}" --arg attempt "${GITHUB_RUN_ATTEMPT:?}" \
        '{revision:$revision,tree:$tree,reference:$reference,reference_tree:$reference_tree,target:"aarch64-linux-musl",native_host:true,
          zig_optimize:"ReleaseSafe",zig_native_tests:true,rust_profile:"verification",runner:$runner,run:$run,attempt:$attempt,
          scope:"isolation alternative only; no arm64 native inventory qualification"}' >"$receipts/product.json"
    printf '%s\n' source-build-static-arm64-complete >"$receipts/build.complete"
    ;;
witness)
    test "$(cat "$receipts/build.complete")" = source-build-static-arm64-complete
    jq -e --arg r "$revision" --arg t "$source_tree" --arg p "$pin" --arg rt "$reference_tree" \
        --arg runner "${RUNNER_NAME:?}" --arg run "${GITHUB_RUN_ID:?}" --arg attempt "${GITHUB_RUN_ATTEMPT:?}" \
        '.revision == $r and .tree == $t and .reference == $p and .reference_tree == $rt and .target == "aarch64-linux-musl" and
         .native_host == true and .zig_native_tests == true and .zig_optimize == "ReleaseSafe" and .rust_profile == "verification" and
         .runner == $runner and .run == $run and .attempt == $attempt' "$receipts/product.json" >/dev/null
    (cd "$products"; sha256sum -c "$receipts/products.sha256")
    verify_products
    mkdir "$out/actual"
    # Exactly the earlier admitted disposable qualification envelope. The
    # outer no-network containment is not itself proof of nested isolation.
    status=0
    docker run --rm --platform linux/arm64 --network none \
        --security-opt seccomp=unconfined --security-opt apparmor=unconfined \
        --cap-add=SYS_ADMIN --cap-add=NET_ADMIN \
        --env VERIFY_EXECUTION=native --env GATE_LINUX_PROFILES=isolation \
        --env TLS_INTEROP_PYTHON=/opt/laputa/cpython/bin/python3.15 \
        --mount "type=bind,source=$source,target=/src-ro,readonly" \
        --mount "type=bind,source=$driver,target=/driver,readonly" \
        --mount "type=bind,source=$probe,target=/probe-source,readonly" \
        --mount "type=bind,source=$products,target=/products,readonly" \
        --mount "type=bind,source=$out/actual,target=/out" \
        "$qualification_image" sh /driver/.github/proof/bpoz331-isolation-arm64-outer.sh >"$out/container.log" 2>&1 || status=$?
    sudo chown -R "$(id -u):$(id -g)" "$out/actual"
    printf '%s\n' "$status" >"$out/container.status"
    cat "$out/container.log"
    (cd "$products"; sha256sum -c "$receipts/products.sha256")
    if [[ "$status" == 0 ]]; then
        test "$(cat "$out/actual/alternative/gate.complete")" = original-and-alternative-native-isolation-pass
        test -s "$out/actual/linux-qualification/results.json"
    fi
    exit "$status"
    ;;
*) exit 2 ;;
esac

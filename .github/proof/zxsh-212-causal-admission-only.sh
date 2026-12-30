#!/usr/bin/env bash
set -euo pipefail
# Causal admission only. Workspace paths are private to this job; no Docker,
# privilege changes, candidate executables or compiler calls.
test "$#" -eq 6
root=$1
source=$2
archive=$3
candidate_archive=$4
unit_archive=$5
producer_admission=$6
target=b29303014216eda9e3ec3625f37d1b89d9003c34
triple=x86_64-unknown-linux-musl
image=oci.17166969.xyz/xsh/test@sha256:b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f
mode=first
digest=5ef7711bdd2defc8432443b31e52dde3505d8524bd6763ed753c272448b0c5d5
receipt="$root/evidence"
producer_job="$receipt/official-producer-job.json"
test -d "$receipt" && test ! -e "$root/bpoz"
: > "$receipt/admission-gates.tsv"
guard() {
    local name=$1 status=0
    shift
    {
        printf 'runner_name=%s\nrun_id=%s\nattempt=%s\n' "${RUNNER_NAME-UNSET}" "${GITHUB_RUN_ID-UNSET}" "${GITHUB_RUN_ATTEMPT-UNSET}"
        hostname
        uname -a
    } > "$receipt/$name.before"
    "$@" || status=$?
    printf '%s\t%s\n' "$name" "$status" >> "$receipt/admission-gates.tsv"
    if [[ "$status" != 0 ]]; then
        printf '%s\n' "$name" > "$receipt/first-refusal"
        printf 'admission-only: %s refused (%s); no further operation\n' "$name" "$status" >&2
        return "$status"
    fi
}
# Exact official producer metadata already checks the historical job and
# original run before any files are installed. Current API receipt is retained
# even if a subsequent original environment guard refuses.
guard official-executor-shape jq -e --arg run "$GITHUB_RUN_ID" --arg attempt "$GITHUB_RUN_ATTEMPT" --arg sha "$GITHUB_SHA" '
 length==1 and .[0].name=="admission-only" and
 .[0].run_id==($run|tonumber) and .[0].run_attempt==($attempt|tonumber) and .[0].head_sha==$sha and
 .[0].status=="in_progress" and .[0].conclusion==null and
 (.[0].id|type)=="number" and (.[0].runner_id|type)=="number" and .[0].runner_id>0 and
 (.[0].runner_name|type)=="string" and (.[0].runner_name|length)>0
' "$receipt/official-executor-jobs.json"
guard pinned-reference-archive bash -euc 'printf "%s  %s\n" "$1" "$2" | sha256sum -c -' verify-reference "$digest" "$archive"
mv "$source" "$root/bpoz"
cd "$root/bpoz"
revision=$(git rev-parse HEAD)
guard source-head test "$revision" = 6658d2f9d2384dc03c78796000cd37fecef5ead4
guard source-tree test "$(git rev-parse HEAD^{tree})" = 1eed10b16dc15b8e25201d6faeea6d81782d58b1
guard source-clean test -z "$(git status --porcelain --untracked-files=all)"
guard source-pin test "$(jq -r .target apps/zxsh/compat/pins.json)" = "$target"
git rev-parse HEAD HEAD^{tree} > "$receipt/source-identities"
# Historical reference setup is exactly the prior source/reference verification
# sequence, minus the unrelated fixture and host preparation.
guard pinned-reference-products bash -euo pipefail -s -- "$root" "$target" "$triple" "$image" "$mode" "$digest" "$archive" <<'REFERENCE'
root=$1 target=$2 triple=$3 image=$4 mode=$5 digest=$6 archive=$7
reference=apps/zxsh/compat/inventory/linux-x86-64-musl/$target/reference.json
oracle="$PWD/.work/tmp/xsh-oracle/zxsh-reference-$(sha256sum "$reference" | cut -d' ' -f1)"
mkdir -p "$(dirname "$oracle")"
git clone --quiet https://github.com/laputa-systems/xsh "$oracle"
git -C "$oracle" checkout --quiet --detach "$target"
test "$(git -C "$oracle" rev-parse HEAD)" = "$target"
test -z "$(git -C "$oracle" status --porcelain --untracked-files=no)"
test "$(sed -n 1p "$oracle/dev/images.lock")" = "$image"
test "$(jq -r .provenance.build.container_image "$reference")" = "$image"
printf '%s  %s\n' "$(jq -r .provenance.build.dockerfile_sha256 "$reference")" "$oracle/Dockerfile.test" | sha256sum -c -
printf '%s  %s\n' "$(jq -r .provenance.build.cargo_lock_sha256 "$reference")" "$oracle/Cargo.lock" | sha256sum -c -
git -C "$oracle" rev-parse --verify 'typing-inference-1040^{commit}'
native=target/$triple/verification
bins="$oracle/$native"
mkdir -p "$bins"
for name in xsh xsht xsh-test-helper; do
    unzip -p "$archive" "srv/zxsh-reference/xsh/$native/$name" >"$bins/$name"
    chmod 755 "$bins/$name"
    key=$(tr '-' '_' <<<"$name")_sha256
    printf '%s  %s\n' "$(jq -er --arg key "$key" '.[$key]' "$reference")" "$bins/$name" | sha256sum -c -
done
unzip -p "$archive" "srv/zxsh-reference/$mode.jsonl" >"$root/evidence/reference.jsonl"
printf '%s\n' "$digest" >"$root/evidence/reference.archive.sha256"
cp "$reference" "$root/evidence/reference-receipt.json"
cp "$(dirname "$reference")/tests.tsv" "$root/evidence/reference-tests.tsv"
REFERENCE
guard exact-producer-artifacts python3 -I -B "$producer_admission" "$candidate_archive" "$unit_archive" "$producer_job" "$root"
# Preserve the exact three previously silent shell tests in original order.
# The bash subprocess reproduces parameter-required semantics but makes
# a missing variable an explicit named refusal rather than unlogged exit.
guard original-runner-name bash -euc 'test "$(jq -er .runner_name "$1")" != "${RUNNER_NAME:?}"' previous "$receipt/producer-job.json"
guard original-run-id bash -euc 'test "${GITHUB_RUN_ID:?}" != 52684470541' previous
guard original-hostname bash -euc 'test "$(hostname)" != runnervmee2he' previous
# The exact previous install sequence follows. No executable is run.
guard install-directory mkdir -p zig-out/bin
for name in zxsh zxsht xsh-test-helper; do
    guard "install-$name" install -m 755 "$root/evidence/products/$name" "zig-out/bin/$name"
    guard "mode-$name" chmod 755 "$root/evidence/products/$name"
done
guard retained-hashes bash -euc 'cd "$1"; sha256sum zxsh zxsht xsh-test-helper' hash-products "$root/evidence/products" >"$receipt/products.sha256"
guard product-producer-hashes cmp "$receipt/products.sha256" "$receipt/producer-products.sha256"
cat > "$receipt/expected-products.sha256" <<'HASHES'
71232dc7c8099f20d95e01207c5ab0bd064ae5313761c65926d93d3ebfc34935  zxsh
d9589519a239243bc427b1ed6b9943d396ad04225ee3e72f84643788f2cdc775  zxsht
b40829a5bc10c040b83b070e4d5b7a93e4099ee866899767dbe679609a620b21  xsh-test-helper
HASHES
guard product-literal-hashes cmp "$receipt/products.sha256" "$receipt/expected-products.sha256"
guard installed-hashes bash -euc 'cd zig-out/bin; sha256sum -c "$1"' verify-installed "$receipt/products.sha256"
# Additional official job comparison, not a substitute for any original guard.
guard official-distinct-runner jq -e --slurpfile producer "$receipt/producer-job.json" --arg envname "$RUNNER_NAME" '
 .[0].id!=$producer[0].id and .[0].run_id!=$producer[0].run_id and
 .[0].runner_id!=$producer[0].runner_id and .[0].runner_name==$envname and .[0].runner_name!=$producer[0].runner_name
' "$receipt/official-executor-jobs.json"
printf 'NONREPRODUCTION: all original admission checks and byte comparisons passed on this one distinct executor. No native/archive/product execution.\n' >"$receipt/result"

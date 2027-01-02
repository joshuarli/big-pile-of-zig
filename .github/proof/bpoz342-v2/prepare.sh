#!/bin/bash
# Run only on the explicitly reviewed proof branches. Never publish a release.
set -euo pipefail
umask 077
test "$#" = 1
mode=$1
case "$mode" in
    controls) test "$GITHUB_REF" = refs/heads/proof/bpoz342-v2-controls ;;
    cohort) test "$GITHUB_REF" = refs/heads/proof/bpoz342-v2-cohort ;;
    *) exit 1 ;;
esac
test "$(uname -sm)" = 'Linux x86_64'
test "$(id -u)" -ne 0
test "$(git -C driver rev-parse HEAD)" = "$GITHUB_SHA"
test "$(git -C acf rev-parse HEAD)" = "$ACF"
test "$(git -C acf rev-parse 'HEAD^{tree}')" = "$ACF_TREE"
test "$(git -C decoder rev-parse HEAD)" = "$DECODER"
test "$(git -C decoder rev-parse 'HEAD^{tree}')" = "$DECODER_TREE"
test "$(git -C decoder hash-object .github/proof/zxsh-ending-causal.py)" = "$DECODER_BLOB"
test "$(git -C decoder hash-object .github/proof/test-zxsh-ending-causal-decoder.py)" = 1009ecc240396cc0b11d4380364149d597e18823
test "$(git -C acf hash-object scripts/zxsh-experimental.py)" = 3890e1708becb8561c8867fb6caac9f225c010d0
test "$(jq -er .target acf/apps/zxsh/compat/pins.json)" = "$RUST"
test -z "$(git -C acf status --porcelain --untracked-files=all)"
proof="$PWD/driver/.github/proof/bpoz342-v2"
bundle="$PWD/bpoz342-v2"
dest="$PWD/control-artifact"
archives="$RUNNER_TEMP/bpoz342-v2-archives"
mkdir -p "$bundle"/{bin,model,provenance} "$dest" "$archives"
install -m 755 "$proof/run" "$bundle/run"
cp "$proof"/{quiet.py,deadline-control.xsh,legacy-inputs.json,cohort-lock.json} "$bundle/"
cp decoder/.github/proof/zxsh-ending-causal.py "$bundle/"
for entry in driver decoder acf; do
    git -C "$entry" rev-parse HEAD
done > "$bundle/provenance/driver-source-revisions"
while read -r name digest; do
    path="scripts/zxsh_endings/$name"
    test "$(git -C acf hash-object "$path")" = "$digest"
    cp "acf/$path" "$bundle/model/"
done <<'MODELS'
lifecycle.py 21ece2461093d9d9b926fc826ba9e4f784dd4596
sets.py 0fe4952de6b89e7887e871f1e1dc3d5d4487cb1f
changed.txt f94e3f31ea0579708d6d656cc131de10a568b5c8
known.txt 20e10ebac4c865d037582c884015fc6179be0902
explore.py 5ba5d0989ff92278ccb1948eb717e432af567df8
spellings.py 6b92730b0ed92ba9be470cdb17e01d067f2b8aac
MODELS
reference="apps/zxsh/compat/inventory/linux-x86-64-musl/$RUST/reference.json"
test "$(git -C acf hash-object "$reference")" = b5f45051eeedbee20fa6068af67b32e9cb25efe5
cp "acf/$reference" "$bundle/provenance/rust-reference.json"
download() {
    local file=$1 id=$2 size=$3 digest=$4
    timeout 150s gh api "repos/$GITHUB_REPOSITORY/actions/artifacts/$id/zip" >"$file"
    test "$(wc -c <"$file")" = "$size"
    printf '%s  %s\n' "$digest" "$file" | sha256sum -c -
    unzip -tq "$file"
}
elf_static() {
    local name=$1
    LC_ALL=C readelf -h -l -d "$bundle/bin/$name" >"$bundle/provenance/$name-elf.txt"
    grep -q 'Advanced Micro Devices X86-64' "$bundle/provenance/$name-elf.txt"
    ! grep -qE 'INTERP|\(NEEDED\)' "$bundle/provenance/$name-elf.txt"
}
unpack_diagnostic() {
    local file=$1 digest=$2
    printf '%s  %s\n' "$digest" "$file" | sha256sum -c -
    python3 -I -B acf/scripts/zxsh-experimental.py unpack "$file" "$archives/diag-product" \
        --sha256 "$digest" --revision "$DIAGNOSTIC" --xsh "$RUST"
    tar -xOzf "$file" manifest.json > "$bundle/provenance/manifest.json"
    jq -e --arg rev "$DIAGNOSTIC" --arg pin "$RUST" '
      .version==("experimental-"+$rev) and .xsh==$pin and .zig=="0.17.1" and
      .target=="x86_64-linux-musl" and .cpu=="x86-64-v3+aes+pclmul+adx" and .optimize=="ReleaseSafe" and
      .native_tests==false and (.sha256|keys)==["xsh-test-helper","zxsh","zxsht"]' "$bundle/provenance/manifest.json"
    install -m 755 "$archives/diag-product/zxsh" "$bundle/bin/diagnostic"
    diagsha=$(jq -er .sha256.zxsh "$bundle/provenance/manifest.json")
    printf '%s  %s\n' "$diagsha" "$bundle/bin/diagnostic" | sha256sum -c -
    elf_static diagnostic
    test "$("$bundle/bin/diagnostic" --version)" = "xsh 0.0.1 ($DIAGNOSTIC)"
}
name="zxsh-experimental-$DIAGNOSTIC-x86_64-linux-musl.tar.gz"
if test "$mode" = controls; then
    jq -e '.==null' "$proof/cohort-lock.json"
    test "$(git -C source rev-parse HEAD)" = "$DIAGNOSTIC"
    test "$(git -C source rev-parse 'HEAD^{tree}')" = "$DIAGNOSTIC_TREE"
    test -z "$(git -C source status --porcelain --untracked-files=all)"
    test "$(jq -er .target source/apps/zxsh/compat/pins.json)" = "$RUST"
    test "$(git -C source hash-object apps/zxsh/src/ending_timing_diagnostic.zig)" = b6379be41317c8a04cd4e19ceee7e11903c0857d
    test "$(git -C source hash-object apps/zxsh/src/eval.zig)" = 51b6c283d35d7bb092a78abafa7a120e7a430e39
    test "$(git -C source hash-object libs/process/src/root.zig)" = 16414a798a648f3d0f34cb1045bd14f29aafef3a
    test "$(git -C source hash-object libs/process/src/status.zig)" = c48dad8dd7512c14e9cd535e0edf915e586fa04b
    test "$(git -C source hash-object apps/zxsh/src/zxsh.zig)" = 632521b77ce88ace84f1f02cec1d0b752ba720df
    test "$(git -C legacy rev-parse HEAD)" = "$LEGACY_DECODER"
    test "$(git -C legacy hash-object .github/proof/zxsh-ending-causal.py)" = 9ae11ba9c26f5450ea429bba01b735363915d364
    # Decoder evidence is small and read-only. Run offline without any executable of the historic fixture.
    download "$archives/v1-archived.zip" 18166214132 17591 22545d8e93e6bb287c970530710cbd6059f8d09e2fd3a334db829116a96b2b45
    python3 -I -B decoder/.github/proof/test-zxsh-ending-causal-decoder.py \
        legacy/.github/proof/zxsh-ending-causal.py "$archives/v1-archived.zip" > "$dest/decoder-controls.json"
    jq -e '.archived_v1_exact_armed==24 and .archived_v1_exact_fd_control==1 and .synthetic_accepted_count==10 and .rejected_count_including_archive_schema_controls==81' "$dest/decoder-controls.json"
    # The previous official diagnostic target, same profile and ISA; no ending suite.
    (cd source; env -u GH_TOKEN ./zig build zxsh-experimental "-Dzxsh-source-revision=$DIAGNOSTIC" -j2 --summary all) |& tee "$dest/diagnostic-build.log"
    test -z "$(git -C source status --porcelain --untracked-files=all)"
    cp "source/zig-out/experimental/$name" "$dest/$name"
    diagarchive=$(sha256sum "$dest/$name" | cut -d' ' -f1)
    unpack_diagnostic "$dest/$name" "$diagarchive"
    jq -n --arg source "$DIAGNOSTIC" --arg tree "$DIAGNOSTIC_TREE" --arg pin "$RUST" \
        --arg archive "$name" --arg archive_sha "$diagarchive" --arg product_sha "$diagsha" \
        --arg decoder_source "$DECODER" --arg decoder_blob "$DECODER_BLOB" --arg run "$GITHUB_RUN_ID" \
        --argjson archive_bytes "$(wc -c <"$dest/$name")" \
        '{schema:2,state:"diagnostic-only-never-publish",source:$source,tree:$tree,xsh:$pin,archive:$archive,archive_sha256:$archive_sha,bytes:$archive_bytes,product_sha256:$product_sha,decoder_source:$decoder_source,decoder_blob:$decoder_blob,run:$run}' > "$bundle/provenance/diagnostic.json"
    cp "$bundle/provenance/"{diagnostic.json,manifest.json,diagnostic-elf.txt} "$dest/"
    binaries=$(jq -nc --arg sha "$diagsha" '{diagnostic:$sha}')
    reviewed=null
else
    # A later coordinator-reviewed proof-only lock is mandatory; no fallback to
    # latest, v1 products, another build or a mutable artifact name.
    lock="$proof/cohort-lock.json"
    jq -e --arg source "$DIAGNOSTIC" --arg tree "$DIAGNOSTIC_TREE" --arg decoder "$DECODER" \
        '.state=="V2_RECORD_CONTROLS_PASSED_RELEASE_HOLD" and .source==$source and .tree==$tree and .decoder==$decoder
        and (.artifact_id|type=="number") and .artifact_id>0 and (.artifact_bytes|type=="number") and .artifact_bytes>0
        and ([.artifact_sha256,.archive_sha256,.product_sha256,.results_sha256,.summary_sha256]|all(type=="string" and test("^[0-9a-f]{64}$")))' "$lock"
    download "$archives/controls.zip" "$(jq -er .artifact_id "$lock")" "$(jq -er .artifact_bytes "$lock")" "$(jq -er .artifact_sha256 "$lock")"
    unzip -p "$archives/controls.zip" "$name" > "$archives/$name"
    unzip -p "$archives/controls.zip" diagnostic.json > "$bundle/provenance/diagnostic.json"
    unzip -p "$archives/controls.zip" controls-results.tar.gz > "$archives/controls-results.tar.gz"
    printf '%s  %s\n' "$(jq -er .results_sha256 "$lock")" "$archives/controls-results.tar.gz" | sha256sum -c -
    tar -xOzf "$archives/controls-results.tar.gz" evidence/summary.json > "$bundle/provenance/controls-summary.json"
    printf '%s  %s\n' "$(jq -er .summary_sha256 "$lock")" "$bundle/provenance/controls-summary.json" | sha256sum -c -
    jq -e --arg sha "$(jq -er .product_sha256 "$lock")" --arg rev "$DIAGNOSTIC" --arg tree "$DIAGNOSTIC_TREE" \
        --arg decoder "$DECODER" --arg blob "$DECODER_BLOB" \
        '.state=="V2_RECORD_CONTROLS_PASSED_RELEASE_HOLD" and .original_executions==0 and .product_sha256==$sha
        and .sources.diagnostic==$rev and .diagnostic_tree==$tree and .decoder_source==$decoder and .decoder_blob==$blob' "$bundle/provenance/controls-summary.json"
    diagarchive=$(jq -er .archive_sha256 "$lock")
    unpack_diagnostic "$archives/$name" "$diagarchive"
    test "$diagsha" = "$(jq -er .product_sha256 "$lock")"
    jq -e --arg archive "$name" --arg sha "$diagarchive" --arg product "$diagsha" \
        --arg rev "$DIAGNOSTIC" --arg tree "$DIAGNOSTIC_TREE" --arg decoder "$DECODER" --arg blob "$DECODER_BLOB" \
        --arg pin "$RUST" \
        '.state=="diagnostic-only-never-publish" and .source==$rev and .tree==$tree and .xsh==$pin and
        .archive==$archive and .archive_sha256==$sha and .product_sha256==$product and
        .decoder_source==$decoder and .decoder_blob==$blob' "$bundle/provenance/diagnostic.json"
    test "$(wc -c < "$archives/$name")" = "$(jq -er .bytes "$bundle/provenance/diagnostic.json")"
    # Authenticate the original three runtime bytes from the preserved v1 plan, never its old diagnostic binary.
    while IFS=$'\t' read -r arm id size digest; do
        download "$archives/$arm.zip" "$id" "$size" "$digest"
    done < <(jq -r '.archives|to_entries[]|select(.key!="diagnostic")|[.key,.value.id,.value.bytes,.value.sha256]|@tsv' "$proof/legacy-inputs.json")
    extract_zxsh() {
        local arm=$1 rev=$2 tar_sha=$3 tar_size=$4
        local file="$archives/zxsh-experimental-$rev-x86_64-linux-musl.tar.gz"
        unzip -p "$archives/$arm.zip" archive.json > "$bundle/provenance/$arm-archive.json"
        jq -e --arg rev "$rev" --arg pin "$RUST" --arg sha "$tar_sha" '.source==$rev and .xsh==$pin and .sha256==$sha' "$bundle/provenance/$arm-archive.json"
        unzip -p "$archives/$arm.zip" "$(basename "$file")" > "$file"
        test "$(wc -c <"$file")" = "$tar_size"
        printf '%s  %s\n' "$tar_sha" "$file" | sha256sum -c -
        python3 -I -B acf/scripts/zxsh-experimental.py unpack "$file" "$archives/$arm-product" --sha256 "$tar_sha" --revision "$rev" --xsh "$RUST"
        install -m 755 "$archives/$arm-product/zxsh" "$bundle/bin/$arm"
    }
    extract_zxsh acf "$ACF" 5b29d0725020fd013009ca4a66c63b7216c47ad3c4aef0db42670ca84b38bad8 59031563
    extract_zxsh f95 "$F95" 635a23e4bd7f023c34ad050e6828c115ad929490900019ec2463cc0a378ecf92 58023545
    unzip -p "$archives/rust.zip" srv/zxsh-reference/xsh/target/x86_64-unknown-linux-musl/verification/xsh > "$bundle/bin/rust"
    chmod 755 "$bundle/bin/rust"
    for arm in acf f95 rust; do
        printf '%s  %s\n' "$(jq -er --arg n "$arm" '.binaries[$n]' "$proof/legacy-inputs.json")" "$bundle/bin/$arm" | sha256sum -c -
        elf_static "$arm"
    done
    binaries=$(jq -c --arg sha "$diagsha" '.binaries|.diagnostic=$sha' "$proof/legacy-inputs.json")
    reviewed=$(cat "$lock")
fi
jq -n --arg mode "$mode" --arg fixture "$FIXTURE" --arg pin "$RUST" --arg source "$DIAGNOSTIC" \
    --arg tree "$DIAGNOSTIC_TREE" --arg decoder "$DECODER" --arg blob "$DECODER_BLOB" \
    --argjson binaries "$binaries" --argjson reviewed "$reviewed" \
    '{schema:2,mode:$mode,fixture:$fixture,reference:$pin,diagnostic_source:$source,diagnostic_tree:$tree,decoder_source:$decoder,decoder_blob:$blob,binaries:$binaries,reviewed_control:$reviewed}' > "$bundle/inputs.json"
(
    cd "$bundle"
    find bin model provenance -type f -print | LC_ALL=C sort | xargs sha256sum
    sha256sum run quiet.py inputs.json zxsh-ending-causal.py deadline-control.xsh legacy-inputs.json cohort-lock.json
) > "$bundle/SHA256SUMS"
(cd "$bundle"; sha256sum -c SHA256SUMS)

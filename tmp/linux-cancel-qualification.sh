set -eu
stable="$PWD/.work/wt/dec3-native-qualification"
refroot="$PWD/.work/wt/dec3-linux/.work/tmp"
xshrepo="$HOME/repos/laputa-systems/xsh"
linux_image='oci.17166969.xyz/xsh/test@sha256:8adf5e3ff2ff0891fb6708a5116557317ab24bc53af2773b55bd807b1df75307'
docker run --rm --init --platform linux/arm64 -v "$PWD:$PWD" -v "$xshrepo:$xshrepo:ro" -w "$stable" -e XSH_REPO="$xshrepo" -e ZXSH_PARITY_EXECUTION=linux-arm64-container -e REFDIR="$refroot" "$linux_image" sh -ec '
git config --global --add safe.directory "$XSH_REPO"
git config --global --add safe.directory "$PWD"
git -C "$XSH_REPO" rev-parse HEAD
ref="$REFDIR/xsh-source/target/aarch64-unknown-linux-musl/verification/xsh"
candidate=.work/tmp/linux-release/bin/zxsh
python3 -I scripts/zxsh-parity.py --candidate "$candidate" --reference "$ref" --reference-provenance "$REFDIR/linux-reference.json"
python3 -I scripts/zxsh-parity.py --native .work/tmp/linux-release/bin/zxsht --reference "$ref" --reference-provenance "$REFDIR/linux-reference.json"
'

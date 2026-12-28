#!/bin/bash
# Timing-only proof of exact prior static native binary on a hosted native VM.
set -euo pipefail
source_sha=479b395fc1384c5102c60571e0ad18a6bce42f1c
evidence_sha=96fa57497866bfa66195cc2c15d13283236cb07f
source="$GITHUB_WORKSPACE/qualification-source"
evidence="$GITHUB_WORKSPACE/qualification-evidence"
proof="$GITHUB_WORKSPACE/proof/.github/proof"
out="$GITHUB_WORKSPACE/timing-out/$ARCH"
image="bpoz11-timing:$ARCH-$source_sha"
archive="$evidence/docs/evidence/bpoz-11-native-proof-run52244554668/$ARCH.zip"
platform="linux/$ARCH"
mkdir -p "$out"
case "$1" in
setup)
  test "$(git -C "$source" rev-parse HEAD)" = "$source_sha"
  test "$(git -C "$evidence" rev-parse HEAD)" = "$evidence_sha"
  test -z "$(git -C "$source" status --porcelain)"
  test "$(uname -m)" = "$EXPECTED_UNAME"
  case "$ARCH" in
    amd64) digest=912f0f0dea4b83a3a7a66414d264b55317c0d8b85c9bedcab78c9420bac59fc2 ;;
    arm64) digest=36e1e13f1cd745b599d7d2fc34d9a2f95e7794fca3c2eab20013a49fcafc3e4d ;;
    *) exit 2 ;;
  esac
  printf '%s  %s\n' "$digest" "$archive" | sha256sum -c -
  printf 'source=%s\nprior_evidence=%s\nworkflow=%s\narch=%s\n' \
    "$source_sha" "$evidence_sha" "$GITHUB_SHA" "$ARCH" > "$out/identity.txt"
  (cd "$source"; sha256sum tests/peers/ssh/Dockerfile.openssh) > "$out/qa-dockerfile.sha256"
  # All network and image building happen before the quiet guest window.
  docker build --platform "$platform" --target qualification -t "$image" \
    -f "$source/tests/peers/ssh/Dockerfile.openssh" "$source/tests/peers/ssh" \
    2>&1 | tee "$out/qa-image-build.log"
  docker image inspect "$image" > "$out/qa-image.json"
  ;;
timing)
  # No source, toolchain or crypto rebuild while measuring. The Python
  # controller and exact static binary run on different guest CPUs.
  docker run --rm --pull never --platform "$platform" --network none \
    --read-only --tmpfs /tmp:rw,exec,nosuid,nodev,size=32m --pids-limit 32 \
    --cap-drop ALL --security-opt no-new-privileges --user "$(id -u):$(id -g)" \
    -v "$archive:/input/prior.zip:ro" -v "$proof:/proof:ro" -v "$out:/out" \
    -e ARCH "$image" sh -ec '
      py=/opt/laputa/cpython/bin/python3.15
      "$py" --version > /out/python-version.txt
      "$py" -B /proof/bpoz11-timing-controller.py --self-test > /out/controller-selftest.txt
      exec "$py" -B /proof/bpoz11-timing-controller.py /input/prior.zip /out "$ARCH"
    ' 2>&1 | tee "$out/controller.log"
  ;;
finish)
  printf '%s\n' 'Hosted bounded diagnostic; guest affinity and accounting cannot establish physical host exclusivity. Formal dudect, independent security audit and production owner signoff remain HELD.' > "$out/disposition.txt"
  (cd "$out"; find . -type f ! -name SHA256SUMS.receipt -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS.receipt)
  ;;
*) exit 2 ;;
esac

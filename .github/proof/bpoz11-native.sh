#!/bin/sh
set -eu
test "$(uname -m)" = "$EXPECTED_UNAME"
git config --global --add safe.directory /src
test "$(git rev-parse HEAD)" = "$SOURCE_SHA"
py=/opt/laputa/cpython/bin/python3.15
ln -sf "$py" /usr/bin/python3
export TESTINGX_FORMAT=verbose
export ZIG_LOCAL_CACHE_DIR=/src/.work/proof-local
export ZIG_GLOBAL_CACHE_DIR=/src/.work/proof-global
case "$1" in
identity)
  case "$ARCH" in
    amd64) archive=zig-0.17.1-x86_64-unknown-linux-musl.tar.xz; digest=ad95fc0936d90300fbedd1f58afc65ff58bc1a51b14b15dc5e9354eacf4ad335 ;;
    arm64) archive=zig-0.17.1-aarch64-unknown-linux-musl.tar.xz; digest=263b3f16a3625a3dcd676424bfebfe12a6b3ef41dd192a44f520c69cc02b5641 ;;
    *) exit 2 ;;
  esac
  printf '%s  %s\n' "$digest" "toolchain/$archive" | sha256sum -c -
  test "$(./zig version)" = 0.17.1
  ./zig env
  grep -Em1 '^(flags|Features)' /proc/cpuinfo || true
  "$py" --version
  ;;
vectors)
  "$py" -B tools/qualification/compare.py self-test
  ./zig build qualification-primitives-bin -Dtarget="$ZIG_TARGET" -Dcrypto=native -Doptimize=ReleaseFast --summary all
  cp zig-out/bin/qualification-primitives /out/
  "$py" tools/qualification/convert_vectors.py vector /out/vectors.txt
  "$py" tools/qualification/convert_vectors.py differential /out/differential.txt
  status=0
  /out/qualification-primitives vectors /out/vectors.txt /out/vector-results.txt || status=1
  "$py" tools/qualification/compare.py vectors /out/vector-results.txt /out/vectors.txt || status=1
  /out/qualification-primitives differential /out/differential.txt /out/native-results.txt || status=1
  exit "$status"
  ;;
compare)
  "$py" tools/qualification/compare.py differential /out/native-results.txt /out/graviola-results.txt /out/differential.txt
  cmp /out/native-results.txt /out/graviola-results.txt
  test "$(wc -l < /out/differential.txt)" -eq 3611
  test "$(wc -l < /out/vector-results.txt)" -eq 5036
  test "$(grep -c ' pass$' /out/vector-results.txt)" -eq 4742
  test "$(grep -c ' skip ' /out/vector-results.txt)" -eq 294
  ;;
*) exit 2 ;;
esac

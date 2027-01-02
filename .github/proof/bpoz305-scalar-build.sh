#!/bin/sh
# One sequential proof job, never a release build/publish workflow.
set -eu
proof=$1
base=$2
candidate=$3
archive=ad95fc0936d90300fbedd1f58afc65ff58bc1a51b14b15dc5e9354eacf4ad335
compiler=54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35
unset ZIG_CANDIDATE_PREFIX ZIG_CANDIDATE_PAYLOAD_SHA256 ZIG_EXE ZIG_LIB_DIR
export ZIG_GLOBAL_CACHE_DIR="$proof/zig-global"
mkdir -p "$proof/products" "$proof/install"
# The unchanged default remains for the historical serial proof. The
# split proof passes exactly one arm to an isolated artifact producer.
case "$#" in
  3) arms="A B C";;
  4) case "$4" in A|B|C) arms=$4;; *) exit 2;; esac;;
  *) exit 2;;
esac
for arm in $arms; do
  case "$arm" in
    A) checkout=$base; revision=7a091b2c1ef55f1330291661565b3791ab18abe8; tree=ecc7d0b7fb6b3c86912419c1ad5d56a2a56cea2f; flag=absent;;
    B) checkout=$candidate; revision=f9f6fc306dda82902d39fb4ddb31e2f35990673b; tree=bc4f7ee017604948ef7da23cb5abe2e2618127a0; flag=false;;
    C) checkout=$candidate; revision=f9f6fc306dda82902d39fb4ddb31e2f35990673b; tree=bc4f7ee017604948ef7da23cb5abe2e2618127a0; flag=true;;
  esac
  (
    cd "$checkout"
    test "$(git rev-parse HEAD)" = "$revision"
    test "$(git rev-parse HEAD^{tree})" = "$tree"
    test -z "$(git status --porcelain --untracked-files=all)"
    test "$(sha256sum toolchain/zig-0.17.1-x86_64-unknown-linux-musl.tar.xz | cut -d' ' -f1)" = "$archive"
    test "$(./zig version)" = '0.17.1'
    test "$(sha256sum ".work/toolchain/linux-x86_64-$archive/bin/zig" | cut -d' ' -f1)" = "$compiler"
    printf '%s\n' "$revision" "$tree" ReleaseFast x86_64-linux-musl "$flag" "$archive" "$compiler" > "$proof/evidence/build-$arm.identity"
    cd apps/zxsh
    set -- build -Dtarget=x86_64-linux-musl -Doptimize=ReleaseFast -Dnative-tests=false "-Dsource-revision=$revision" -j1 --prefix "$proof/install/$arm" --verbose --summary all
    if [ "$flag" != absent ]; then
      set -- "$@" "-Dexperimental-scalar-compare=$flag"
    fi
    printf '%s\n' "$@" > "$proof/evidence/build-$arm.argv"
    ../../zig "$@" > "$proof/evidence/build-$arm.log" 2>&1
    test -z "$(git status --porcelain --untracked-files=all)"
    mkdir -p "$proof/products/$arm"
    for tool in zxsh zxsht xsh-test-helper; do
      test -x "$proof/install/$arm/bin/$tool"
      ln "$proof/install/$arm/bin/$tool" "$proof/products/$arm/$tool"
    done
    sha256sum "$proof/products/$arm/"* > "$proof/evidence/build-$arm.sha256"
  )
done

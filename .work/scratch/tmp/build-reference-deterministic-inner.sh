#!/bin/sh
set -eu
cpus=$1
oracle=/home/josh/repos/big-pile-of-zig/.work/tmp/xsh-oracle/rev-065c8f9889fd66af89a88f73cb46bd0fcc00a312
toolchain=/root/.rustup/toolchains/nightly-2026-11-09-x86_64-unknown-linux-musl
cd "$oracle"
export HOME=/home/compat
export PATH="$toolchain/bin:/usr/local/bin:/usr/local/sbin:/usr/sbin:/sbin:/usr/bin:/bin:/opt/laputa/bin:/opt/mold/bin"
export CARGO_INCREMENTAL=0
export CARGO_BUILD_JOBS=8
export CARGO_PROFILE_VERIFICATION_CODEGEN_UNITS=1
export CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER=rust-lld
export CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_RUSTFLAGS='-C target-feature=+crt-static -C link-arg=--defsym=__isoc23_sscanf=sscanf -C link-arg=--defsym=__isoc23_strtol=strtol'
echo "reference deterministic exact build cpus=$cpus start=$(date -u +%FT%TZ)"
echo "cargo=$(cargo --version) rustc=$(rustc --version)"
echo "codegen_units=$CARGO_PROFILE_VERIFICATION_CODEGEN_UNITS rustflags=$CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_RUSTFLAGS"
exec taskset -c "$cpus" cargo build --locked --offline --profile verification --target x86_64-unknown-linux-musl -p xsh -p xsht --bin xsh --bin xsht --bin xsh-test-helper

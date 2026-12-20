#!/bin/sh
set -eu
cpus=$1
cd /home/josh/repos/big-pile-of-zig/.work/tmp/xsh-oracle/rev-065c8f9889fd66af89a88f73cb46bd0fcc00a312
export CARGO_PROFILE_VERIFICATION_CODEGEN_UNITS=1
export CARGO_BUILD_JOBS=8
echo "reference deterministic build cpus=$cpus start=$(date -u +%FT%TZ)"
exec taskset -c "$cpus" cargo build --locked --profile verification --target x86_64-unknown-linux-musl -p xsh -p xsht --bin xsh --bin xsht --bin xsh-test-helper

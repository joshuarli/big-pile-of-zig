set -eu
git config --global --add safe.directory '*'
cd "$XSHSRC"
rustc -vV | head -3
cargo build --locked --profile verification --target aarch64-unknown-linux-musl -p xsh --bin xsh -p xsht
ls -l "$CARGO_TARGET_DIR"/aarch64-unknown-linux-musl/verification/xsh "$CARGO_TARGET_DIR"/aarch64-unknown-linux-musl/verification/xsht

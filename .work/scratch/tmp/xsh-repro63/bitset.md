At `laputa-systems/xsh@1c46b7cc9a80f9e84971ab0be604936df78be4fe`, moving `0.bit_or(-1)` into a pure function changes an `integer-bitset` error into a successful value. `docs/SPEC.md:685-687` requires a failure for a negative mask. The scalar evaluator selects these methods at `src/runtime/eval/indexed/full/scalar_calls.rs:1240-1245` and applies the bitwise operations at lines 917-919 without the sign check in `src/runtime/eval/lowered_ops.rs:1902-1925`.

Alpine Linux 3.24.2 x86-64, Linux 7.2.9-2-stable, rustc 1.102.0-nightly (5b7b37aef 2026-11-08), cargo 1.102.0-nightly (c07ac2c4d 2026-11-06).

### Reproduction

```sh
docker build --no-cache --progress=plain -t xsh-repro-1c46b7cc9 - <<'EOF'
FROM oci.17166969.xyz/xsh/test@sha256:dab9277ced46529d1845ade78b6b7e82761790f898fc2bdbf4114cbb26e401c5
ADD --checksum=sha256:c07f86c2904c64a52f9a04b6f140334d9925dc9587722edcf490ebc3adf6db01 https://codeload.github.com/laputa-systems/xsh/tar.gz/1c46b7cc9a80f9e84971ab0be604936df78be4fe /source.tar.gz
WORKDIR /src
RUN tar -xzf /source.tar.gz --strip-components=1
RUN cargo build --locked -j2 -p xsh --bin xsh --target x86_64-unknown-linux-musl && cp target/x86_64-unknown-linux-musl/debug/xsh ./xsh && cargo clean
CMD ["sh", "-ec", "cat >case.xsh && ./xsh case.xsh"]
EOF
status=0
output=$(
docker run --rm -i xsh-repro-1c46b7cc9 2>&1 <<'XSH'
pure bits() -> Int { 0.bit_or(-1) }
print (bits())
XSH
) || status=$?
printf '%s\nexit %s\n' "$output" "$status"
test "$status" = 3 && case "$output" in
  *"err: integer-bitset:"*) exit 0 ;;
  *) exit 1 ;;
esac
```

The assertion fails. The pure call prints

```text
-1
exit 0
```

The same image ran `print (0.bit_or(-1))` directly and exited 3 with

```text
err: integer-bitset: bitset methods require non-negative Int operands
```

Changing the method in the pure example to `bit_and` printed `0` and exited 0. With `pure bits(a: Int) -> Int { a.bit_or(-1) }`, `bits(0)` returned `-1`. Changing only the argument type to `UInt` restored the `integer-bitset` failure.

At `laputa-systems/xsh@1c46b7cc9a80f9e84971ab0be604936df78be4fe`, evaluating a generic constructor through a forward constant reference reports an empty container even though the initializer contains only an integer. `docs/SPEC.md:628-634` permits constructors over constants. `src/sema/constants.rs:3420-3432` checks the inner declaration before the pending constructor types are finalized at `src/sema/constants.rs:4047-4055`.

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
docker run --rm -i xsh-repro-1c46b7cc9 <<'XSH'
type Box[T] = {value: T}
const outer = Box(value: inner)
const inner = Box(value: 1)
XSH
```

The script should exit 0. It exits 2 and prints

```text
err[check.const]: const empty containers require a concrete type annotation
  case.xsh:3:1
  const inner = Box(value: 1)
  ^^^^^^^^^^^^^^^^^^^^^^^^^^^ constant preparation failed
```

The same image exited 0 in both controls. Moving `inner` above `outer` was sufficient. Keeping the original order and declaring `const inner: Box[Int] = Box(value: 1)` also worked.

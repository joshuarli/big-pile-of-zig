At `laputa-systems/xsh@840b777c6c63113c9224a7cf968a55e7d580596e`, a script consisting of one generic function declaration exits 2 with `compact.indexed-build` when the body returns an `Err` from a guard and then returns an unannotated parameter. The function is never called. `xsht check` reports only this diagnostic, which indexed lowering raises ([blocker](https://github.com/laputa-systems/xsh/blob/840b777c6c63113c9224a7cf968a55e7d580596e/src/runtime/eval/lower.rs#L6189-L6204)). `docs/PERFORMANCE-INFERENCE.md` classes this diagnostic on type-checked programs as missing inference ([docs](https://github.com/laputa-systems/xsh/blob/840b777c6c63113c9224a7cf968a55e7d580596e/docs/PERFORMANCE-INFERENCE.md#L504)). The same script exits 0 when `value` is annotated `: Int`, when the guard returns `value` instead of `Err("bad")`, or when the body ends with `1` instead of `value`. An `if flag { return Err("bad") }` guard and an `fn` declaration fail the same way.

**Environment** Debian 12.12 aarch64, Linux 6.18.58, rustc 1.102.0-nightly (5b7b37aef 2026-11-08).

**Reproduction**

Save this as `Dockerfile` in an empty directory and run `docker build --no-cache - < Dockerfile`. The final step fails while XSH refuses the declaration.

```dockerfile
FROM rust:1.91-slim-bookworm@sha256:8514999d4786ef12efe89239e86b3d0a021b94b9d35108c8efe6c79ca7dc1a65
RUN apt-get update && apt-get install -y --no-install-recommends clang libssl-dev make pkg-config
ADD https://codeload.github.com/laputa-systems/xsh/tar.gz/840b777c6c63113c9224a7cf968a55e7d580596e /xsh.tar.gz
RUN mkdir /xsh && tar -xzf /xsh.tar.gz -C /xsh --strip-components=1
WORKDIR /xsh
RUN uname -sr && uname -m && cat /etc/debian_version && rustc -V && cargo build --locked --profile verification --bin xsh
COPY <<'XSH' /case.xsh
pure choose(flag: Bool, value) { return Err("bad") when flag; value }
XSH
RUN status=0; target/verification/xsh /case.xsh > /out 2>&1 || status=$?; \
    cat /out; echo "xsh exit $status"; \
    test "$status" -eq 0
```

```text
err[compact.indexed-build]: this function cannot be compiled yet: generic body is outside the supported parameter projection path
  /case.xsh:1:32
  pure choose(flag: Bool, value) { return Err("bad") when flag; value }
                                 ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ this function cannot be compiled yet: generic body is outside the supported parameter projection path
xsh exit 2
```

The zxsh campaign pin `laputa-systems/xsh@389b6ab570f1ac8dd39645d4c909af0413895908` emits the same diagnostic and exits 2 (native macOS arm64, verification profile).

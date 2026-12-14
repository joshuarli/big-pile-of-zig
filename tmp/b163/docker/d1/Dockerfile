FROM rust:1.91-slim-bookworm@sha256:8514999d4786ef12efe89239e86b3d0a021b94b9d35108c8efe6c79ca7dc1a65
RUN apt-get update && apt-get install -y --no-install-recommends clang libssl-dev make pkg-config
ADD https://codeload.github.com/laputa-systems/xsh/tar.gz/8548e280d05d4ffa47a534c18d605001a5adf5b1 /xsh.tar.gz
RUN mkdir /xsh && tar -xzf /xsh.tar.gz -C /xsh --strip-components=1
WORKDIR /xsh
RUN uname -sr && uname -m && cat /etc/debian_version && rustc -V && cargo build --locked --profile verification --bin xsh
COPY <<'XSH' /case.xsh
let opts = cli.applet(["-a", "x", "-b"], {a: {form: "-a V", repeated: true}, b: {form: "-b", default: false, conflicts: "a"}})?
let values: List[Str] = opts.a
print ${values.len()}
XSH
RUN status=0; target/verification/xsh /case.xsh > /out 2>&1 || status=$?; \
    cat /out; echo "xsh exit $status"; \
    test "$status" -eq 0

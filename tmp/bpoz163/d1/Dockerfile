FROM rust:1.91-slim-bookworm@sha256:8514999d4786ef12efe89239e86b3d0a021b94b9d35108c8efe6c79ca7dc1a65
RUN apt-get update && apt-get install -y --no-install-recommends clang libssl-dev make pkg-config
ADD https://codeload.github.com/laputa-systems/xsh/tar.gz/6dc39da71968bcd8c4a155252231a36d251db0dd /xsh.tar.gz
RUN mkdir /xsh && tar -xzf /xsh.tar.gz -C /xsh --strip-components=1
WORKDIR /xsh
RUN uname -sr && uname -m && cat /etc/debian_version && rustc -V && cargo build --locked --profile verification --bin xsh
COPY <<'XSH' /case.xsh
let opts = cli.applet(["--a", "x", "--b"], {a: {kind: "Str", repeated: true}, b: {kind: "Bool", conflicts: "a"}})?
let values: List[Str] = opts.a
XSH
RUN status=0; target/verification/xsh /case.xsh > /out 2>&1 || status=$?; \
    cat /out; echo "xsh exit $status"; \
    test "$status" -eq 0

## Summary

At laputa-systems/xsh@a5cdff1d636be9a2e21e74003c61d460794d206d, a parallel worker starts its temporary path counter at zero (src/runtime/eval.rs:5150) while sharing the caller's test root. The counter supplies the filename suffix (src/runtime/eval/modules.rs:154). A parent and two workers can therefore all use the same path, letting one test.expect call overwrite another worker's script before it runs.

## Environment

Alpine Linux 3.24.2 x86_64, Linux 7.2.9-2-stable, rustc 1.102.0-nightly (5b7b37aef 2026-11-08), x86_64-unknown-linux-musl.

## Reproduction

Run in an empty directory.

```sh
rev=a5cdff1d636be9a2e21e74003c61d460794d206d
docker build --no-cache --platform linux/amd64 --build-arg REV="$rev" -t "xsh-worker-$rev" - <<'DOCKERFILE'
FROM oci.17166969.xyz/xsh/test@sha256:dab9277ced46529d1845ade78b6b7e82761790f898fc2bdbf4114cbb26e401c5
WORKDIR /src
ARG REV
RUN git init -q && git fetch --depth=1 https://github.com/laputa-systems/xsh.git "$REV" && git checkout -q FETCH_HEAD
ENV CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_RUSTFLAGS="-C target-feature=+crt-static -C link-arg=--defsym=__isoc23_sscanf=sscanf -C link-arg=--defsym=__isoc23_strtol=strtol"
RUN cargo build -j4 --locked --profile verification --target x86_64-unknown-linux-musl -p xsht --bin xsht
DOCKERFILE
docker run --rm -i "xsh-worker-$rev" sh -c 'cat > tests/unique.xsh && target/x86_64-unknown-linux-musl/verification/xsht test tests/unique.xsh' <<'XSH'
test distinct { |ctx|
  let parent = test.temp_path(ctx, name: "x")
  let paths = [1, 2] |> par-map(jobs: 2) { |_| test.temp_path(ctx, name: "x") }
  assert parent not in paths
}
XSH
```

```text
AssertionError.Failed: assertion failed: parent not in paths
left: p"/tmp/xsh-test-1-1797644592616191839-0-distinct/x-1"
right: [p"/tmp/xsh-test-1-1797644592616191839-0-distinct/x-1", p"/tmp/xsh-test-1-1797644592616191839-0-distinct/x-1"]
```

## Fix

Give each native test invocation one counter and share it with descendant workers. A relaxed atomic increment assigns a unique suffix without ordering script execution. The regression exercises the script paths returned by the parent and both workers.

Closes #828.

## Tested

I ran the reproduction with fresh no-cache builds, changing only rev to 42ed4cfd28cadf8252331d6e218ef0afc8463e7c for the second run. The original exited 1. The second exited 0.

```text
test result: FAILED. 0 passed; 1 failed; 0 skipped
test result: ok. 1 passed; 0 failed; 0 skipped
```

The Linux verification build passed xsht check and xsht lint on tests/xsh/test-declarations.xsh and all 25 focused native tests. Four concurrent xsht processes exercising worker scripts saw four failures in 100 runs at the branch base and zero in 100 with the fix.

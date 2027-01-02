# Prefilter performance experiments: not for integration

Base: BPOZ `7a091b2c1ef55f1330291661565b3791ab18abe8`.
Donor: Baskingspot/aho-corasick `072672a2056e78e0586798c3a333e9f5f435edc9`.
Donor backport under test: BPOZ `27acacfa41f4ced20efbdd7d6415cf1838d1440c` (#267).
This branch is reproducibility evidence, not a proposed integration change.
Both delta patches apply independently to the backport, not to each other.

Native Linux x86_64 musl, pinned Zig 0.17.1 via repository `./zig`,
`-j1 -O ReleaseFast -target x86_64-linux-musl -mcpu=x86_64_v2` for
every compilation module. Pin execution to CPU 7. No exclusive physical host;
A/A identifies observed noise. Do not interpret noisy ratios or synthetic gains
as production qualification. CSV is unedited process CPU/wall nanoseconds and
result checksum; every arm within each row used the same input and checksum.

## Full differential benchmark

Use the backport's `libs/aho-corasick/bench/prefilter_differential.zig` as
`bench.zig` against base, donor, or either trial source. Compile e.g.
```sh
./zig build-exe -j1 -O ReleaseFast -target x86_64-linux-musl -mcpu=x86_64_v2 \
  --dep aho-corasick -Mroot=bench.zig \
  -target x86_64-linux-musl -mcpu=x86_64_v2 -O ReleaseFast \
  -Maho-corasick=libs/aho-corasick/src/root.zig -femit-bin=bench
taskset -c 7 ./bench on matcher near5 800
```

Engines nfa, dfa, matcher; five workloads each: sparse1, sparse5, miss5,
near5, dense5. Six blocks per workload, each A (base), B (ON), A2 (same base),
OFF (same candidate with prefilter=false); reverse every second block.
Iterations 800 except dense5=160. No concurrent benchmark processes.
Ratios are median and extrema of within-block A/other; >1 means faster
candidate. The raw donor and separated-trial rows preserve all adverse cases.

## Isolated scalar diagnostic

`scalar-near.zig` uses a comptime Matcher in a noinline count function,
independent binary per arm. Create mode.zig with exactly
`pub const enabled = true;` (ON) or `pub const enabled = false;` (OFF):
```sh
./zig build-exe -j1 -O ReleaseFast -target x86_64-linux-musl -mcpu=x86_64_v2 \
  --dep aho-corasick --dep mode -Mroot=scalar-near.zig \
  -target x86_64-linux-musl -mcpu=x86_64_v2 -O ReleaseFast \
  -Maho-corasick=libs/aho-corasick/src/root.zig -Mmode=mode.zig \
  -femit-bin=scalar
taskset -c 7 ./scalar near5 600
```
Orders A, ON, A2, OFF then reversed, six blocks, 600 iterations except
dense5=160. A/A same binary and OFF the original donor OFF binary.
Use nm -S and objdump -d --disassemble=scalar-near.count to inspect codegen.
For old vs OFF, ignore only absolute symbol/table addresses and the PC:
321 bytes each with identical instructions/registers/relative control flow.
Original ON has 256-byte count and 461-byte separate scalar helper.
Private always-inline trial does not remove that helper (3538-byte count).
The backoff-return trial removes it (1238-byte count), but neither
demonstrates sufficient near/dense recovery. Sparse remains promising.
Do not promote either trial or the donor default on this evidence.

Next hypothesis: prevent pointer escape of immutable tables and haystack
across filtered helper calls. Keep the mutable cursor/state as a separate
argument and retain the original scalar specialization; verify codegen and
same-checksum behavioral controls, then repeat the entire 15-row matched suite
with A/A and OFF controls on a genuinely quiet host. Require near/dense within
matched baseline noise while retaining sparse gains. No cherry-picked
benchmark subset.

## Receipt archive

`receipts.tar.gz` contains exact CRLF CSV bytes, both independent source
patches, isolated harness, disassembly, binary identities, unit and fuzz logs,
and summaries. Extract and check `sha256sum -c SHA256SUMS`.
The separated trial passed 38/38 focused native units and 15/15 fuzz suites,
and all 360 full-suite checksums matched. It still failed the performance gate:
Matcher near 0.800 [0.746,0.891] A/A 1.048 [1.002,1.188]; dense 0.658
[0.623,0.740] A/A 0.969 [0.854,1.057]. Sparse1 and sparse5 15.45x
and 5.69x respectively do not justify those regressions. Original donor remains
a held draft; no product change or default promotion.

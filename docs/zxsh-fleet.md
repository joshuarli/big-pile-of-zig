# Experimental Linux fleet comparison

Rust remains the production default. From the repository root, use trusted local
repositories, retained binaries and the matching Linux parity selection receipt.
Omit `--compare-zxsh` to measure Rust alone. The host needs Python 3.11+,
`perf-gate-ready`, Git, tar and the running `bpoz-linux-fixtures` Docker fixture
with the checkout and binaries mounted at the same paths.

```sh
python3 -I scripts/zxsh-fleet.py --receipt "$SELECTION" --xsh "$XSH" \
  --stuff "$STUFF_REPO" --buildlib "$BUILDLIB_REPO" --compare-zxsh "$ZXSH"
docker exec --user 1000:1000 --workdir "$PWD" bpoz-linux-fixtures \
  python3 -I scripts/test-zxsh-fleet.py
```

The script checks executable digests and archives pinned commits into the printed
`.work/tmp` directory. It calls the unchanged XSH entry points directly. This
excludes production launcher selection, remote services and fleet writes.
In the cold probes, each process has a fresh home, project and temp directory. Keep
`inputs.json`, `samples.jsonl` and `summary.json` together. Samples retain raw
streams, child status, filesystem inventory and resource counters. A nonzero
exit or missing summary invalidates a comparison. A failed run leaves
`pending.json`, with its `differences`, instead of a summary.

## Repeated fleet operations

To compare the same Rust revision with its production build settings, add both
dist arguments. `--xsh` still authenticates the verification binary against the
selection receipt. Only the dist binary runs as the reference in this mode.
Use a trusted build record with `xsh_commit`, `cargo_lock_sha256`, `rustc`,
`target`, `profile`, `sha256`, `libc`, `cflags`, `rustflags` and the Cargo
argument array `argv`. The runner checks for the locked `6aa5a740` Linux
x86-64-v3 musl dist build, including its compiler flags and feature
selection. Consumer release pins remain untouched.

```sh
python3 -I scripts/zxsh-fleet.py --receipt "$SELECTION" --xsh "$XSH" \
  --stuff "$STUFF_REPO" --buildlib "$BUILDLIB_REPO" --compare-zxsh "$ZXSH" \
  --production-xsh "$DIST_XSH" --production-receipt "$DIST_BUILD_JSON"
```

XSH's published Linux binaries link the Crabc C library, while the dist build
above links stock musl. Add `--shipped-xsh "$SHIPPED_XSH"` to run the published
binary beside it, as further launches that leave the others and their order
unchanged. No release exists at `6aa5a740`. The runner accepts only the x86-64
Linux executable of `release-dfc8c4a9`, by its SHA-256. That is two commits
later, which change only Lean proof sources. Its ratio to the dist build covers
the whole shipped configuration: besides the C library, it routes Rustix through
libc instead of raw system calls and links with mold as a static PIE.

Repomod inventories four workflows and seven composite actions in the archived
Buildlib tree. It then checks language tags with the XSH tag deliberately omitted
to exercise a warning. Buildlib's CI filter maps `work/tickets/` through its checked-in
path table and reports a failed `ci-filter` dependency from `CI_NEEDS`. Every
invocation checks status and both output streams, including the expected exit 1.

### Cache modes

With `--production-xsh`, each of six repetitions gives every operation four
fresh homes, or five with `--shipped-xsh`, and launches a new process for each
row, in this order. The order of homes reverses on every other repetition.
Figures use the measured modes only.

| Home | Launch | Measured | Required evidence |
| --- | --- | --- | --- |
| Rust | `rust-cold` | yes | receipt: every entry lookup missed and was stored |
| | `rust-promote` | no | receipt: hit, proof promoted |
| | `rust-warm` | yes | receipt: hit, trusted proof, no module prepared |
| ZXSH, no cache | `zxsh-off` | yes | no cache files |
| | `zxsh-off-profile` | no | profile: disabled, verified |
| ZXSH cache | `zxsh-fill` | yes | empty before, the program's entries and `.exe-id-v1` after |
| | `zxsh-warm` | yes | every entry keeps its size, inode and mtime |
| | `zxsh-warm-profile` | no | profile: hit, decoded, verified, nothing prepared |
| ZXSH fill profile | `zxsh-fill-profile` | no | profile: miss, verified |
| Shipped Rust | `shipped-cold`, `-promote`, `-warm` | cold and warm | as for Rust |

The two warm modes differ. A trusted Rust hit reuses the proof that an earlier
launch promoted. ZXSH has no trusted state and verifies the program on every
hit, so it needs no promotion launch. A program with commands is stored whole,
as its interface and as the command that ran, and a hit loads only the last two.
The runner requires those three entries, so it rejects builds before #109, such
as the published `a181c6c5`. Measure those with the runner of their revision.
A ZXSH miss replaces its entries by rename, so unchanged entries together with
the hit profiled next in the same home establish `zxsh-warm` indirectly.
Profiled launches never enter the timing figures. Measured Rust launches write
their short receipt and measured ZXSH launches write no record.

The runner sets `XSH_PREPARED_CACHE=on` for the ZXSH cached modes only. Rust
reads any relative value there as off. It requests
`XSH_PREPARED_CACHE_RECEIPT` from Rust only, because ZXSH disables its cache
when that variable is set. **Earlier runs of this script set it for both
interpreters, so their ZXSH figures are uncached.**

Cold means an empty prepared cache in a new home. The OS page cache is left
intact and holds the executables and sources. `zxsh-fill` also digests the
loaded part of the executable, which each new home needs once. Linux carries
the launcher's peak memory across exec, so an RSS reading near
`launcher_maxrss_bytes` is only an upper bound for the interpreter.

The run then compares the four Buildlib lifecycle probes between the Rust
binaries and ZXSH with default settings, in fresh homes. Rust fills its cache
there and ZXSH has none. Any failed check drops that case's figures and makes
the run exit 1. `aggregate_throughput` divides 24 operations per mode by summed
process CPU or elapsed time. Its paired ratios use summed CPU across the four
operations at each repetition.

### Cache modes on main with the shipped Rust binary, 2026-12-22

The same Rust dist binary, inputs, modes and guest as at the release source
below, with two additions. The ZXSH is the one that Linux selection receipt
`20261222T233344Z-selection-3026` names: main at `803c911d`, ReleaseSafe,
73,737,128 bytes, SHA-256
`62bc0fd023b7f2aeb8eb8622406d10d925e609f18269d50d3f7122c02d193792`. It has the
command-specific and compact cache entries, the filesystem and regex work and
the preparation savings merged from #106 to #122. The published Rust binary of
`release-dfc8c4a9` (32,240,512 bytes, SHA-256
`633c29623823c9d6b1305822936ba70320eb9750541f63ce6d946d18d26d26b2`) runs beside
the dist build. **Treat the timings as exploratory**: the guest is shared.

Every launch of the three runtimes agreed on stdout, stderr, status and files,
in all four operations and all four lifecycle probes, and every cache check
held. Medians of six launches per mode, CPU ms, then wall ms, then peak RSS MiB:

| Operation | Rust dist cold | Rust dist warm | Shipped cold | Shipped warm | ZXSH uncached | ZXSH fill | ZXSH warm, verified |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Repomod workflows | 2981 / 2954 / 538 | 151 / 152 / 30 | 2782 / 2758 / 539 | 146 / 146 / 31 | 630 / 642 / 169 | 681 / 696 / 181 | 26.5 / 26.8 / ≤23 |
| Repomod language tags | 3466 / 3442 / 544 | 207 / 207 / 45 | 3257 / 3226 / 545 | 194 / 194 / 46 | 651 / 663 / 170 | 716 / 725 / 194 | 74.1 / 74.7 / 25 |
| Buildlib paths | 18.7 / 18.9 / 29 | 5.6 / 5.8 / ≤23 | 17.8 / 18.1 / 29 | 5.3 / 5.5 / ≤23 | 5.6 / 5.9 / ≤23 | 16.4 / 16.8 / ≤23 | 2.2 / 2.5 / ≤23 |
| Buildlib failed job | 18.5 / 18.6 / 29 | 5.5 / 5.6 / ≤23 | 18.2 / 18.4 / 30 | 5.2 / 5.5 / ≤23 | 5.4 / 5.7 / ≤23 | 15.9 / 16.3 / ≤23 | 1.9 / 2.2 / ≤23 |

Median paired CPU ratio, ZXSH over the Rust dist build, at `b59c8892` and then
at `803c911d` (range). Below 1, ZXSH uses less:

| Operation | Uncached / cold | Fill / cold | Uncached / warm | Warm / warm |
| --- | ---: | ---: | ---: | ---: |
| Repomod workflows | 0.24 → 0.21 (0.20–0.23) | 0.25 → 0.23 (0.22–0.23) | 5.39 → 4.18 (4.12–4.40) | 0.99 → 0.18 (0.17–0.20) |
| Repomod language tags | 0.23 → 0.19 (0.19–0.19) | 0.24 → 0.21 (0.20–0.21) | 4.15 → 3.14 (3.08–3.17) | 1.09 → 0.36 (0.35–0.37) |
| Buildlib paths | 0.32 → 0.30 (0.29–0.35) | 0.83 → 0.87 (0.86–1.08) | 1.05 → 0.99 (0.97–1.13) | 0.41 → 0.40 (0.37–0.41) |
| Buildlib failed job | 0.31 → 0.29 (0.27–0.32) | 0.85 → 0.87 (0.82–0.92) | 1.04 → 0.97 (0.69–1.05) | 0.40 → 0.35 (0.22–0.38) |
| All four, summed | 0.23 → 0.20 (0.20–0.21) | 0.25 → 0.22 (0.22–0.22) | 4.45 → 3.49 (3.45–3.59) | 1.01 → 0.28 (0.28–0.29) |

The same ratios over the shipped binary, and the shipped binary over dist:

| Operation | Uncached / shipped cold | Fill / shipped cold | Warm / shipped warm | Shipped / dist, cold | Shipped / dist, warm |
| --- | ---: | ---: | ---: | ---: | ---: |
| Repomod workflows | 0.23 (0.22–0.24) | 0.24 (0.24–0.25) | 0.18 (0.17–0.21) | 0.94 (0.90–0.95) | 0.97 (0.96–0.97) |
| Repomod language tags | 0.20 (0.19–0.20) | 0.22 (0.21–0.22) | 0.38 (0.38–0.39) | 0.94 (0.93–1.02) | 0.94 (0.91–0.95) |
| Buildlib paths | 0.31 (0.30–0.34) | 0.92 (0.88–1.09) | 0.41 (0.39–0.43) | 0.94 (0.93–1.04) | 0.95 (0.93–1.00) |
| Buildlib failed job | 0.30 (0.29–0.31) | 0.87 (0.83–0.98) | 0.37 (0.35–0.39) | 0.96 (0.94–1.08) | 0.95 (0.62–1.03) |
| All four, summed | 0.21 (0.21–0.21) | 0.24 (0.23–0.24) | 0.30 (0.30–0.31) | 0.94 (0.92–0.99) | 0.95 (0.94–0.96) |

**Warm ZXSH now uses less CPU than warm Rust in every operation**, while it
still verifies the program it runs on every hit and Rust reuses a stored proof.
The largest ratio of any pair in either run is 0.45. An uncached ZXSH
launch still costs 3.5 times a warm Rust one, summed, so the gain needs
the cache, which stays off by default. The shipped binary is about 5% cheaper
than dist. Over both runs single warm pairs ranged from 0.62 to 1.32, so read
that as a small difference.

Rust's warm Repomod launches took about 16% more CPU than in the first run at
`b59c8892`, and 8% and 12% more than in the second, with the same binary. The
cause is not established, and it may flatter the warm ratios. Against that first
run's Rust medians, warm ZXSH would be at 0.20 and 0.41 on the two Repomod
operations.

Operations per CPU-second across the four were 0.62 for Rust dist cold, 10.8
warm, 0.66 and 11.4 for the shipped binary, 3.08 for ZXSH uncached, 2.80 while
filling and 37.8 warm. Rust's prepared files hold 1.9 MB for workflows and 9.8 MB
for language tags. ZXSH's hold 4.5 and 5.5 MB, of which a hit reads the interface
(0.1 MB) and the command (0.9 or 1.9 MB). Each was 14.9 MB at `b59c8892`.

**Where ZXSH time goes.** In the profiled warm workflows launches, reading,
decoding and validating took 9 of 24 ms CPU, evaluation 14 ms and verification
1 ms, because that command reaches little of the program. For language tags,
verification took 26 of 73 ms and evaluation 35 ms. Uncached, type checking took
281 of 626 ms and stays the largest stage.

**Lifecycle probes.** Median CPU ms, Rust dist / shipped / ZXSH uncached: ready
64.4 / 60.7 / 17.9, exit 7 63.7 / 60.6 / 17.8, timeout 79.8 / 77.3 / 38.9,
SIGTERM 63.9 / 59.9 / 18.2. No live descendants remained in any probe.

**Repeatability.** An identical second run also passed. Its summed warm ratios
were 0.28 (0.25–0.32) over dist and 0.29 (0.26–0.33) over the shipped binary.
All its summed ratios were within 3% of these, and those of each operation
within 6%.

**Limits.** Those listed for `773bf4f6` below apply, except that this candidate
includes #81 and #92 and that a Crabc-linked binary is now measured. The
selection receipt is qualifying with 6,019 matches, no difference and one case
that needs macOS. This revision has no full release
qualification. All four operations are short, so they say little about programs
that spend most of their time running, such as a whole-repository lint.

Local runs `zxsh-fleet-1cbdtm0n` (figures above) and `zxsh-fleet-oiff1_k8`
recorded 360 samples each. SHA-256 of their `samples.jsonl` files:
`d80594322a7ea1716a38d08a9f19ecf5f64e6a85160aedff381e5d99d7f3fa82` and
`5fdc729e0b4c9d09706dbf61914d476729a244122f005c5c8bcc81f0b4b46afd`.

### Cache modes at the release source, 2026-12-22

The same runner, Rust binary, inputs and guest as in the next two sections, with
the ZXSH that Linux selection receipt
`20261222T185627Z-selection-1941337` names: ReleaseSafe `b59c8892`,
73,177,704 bytes, SHA-256
`e827768ac4035f4c2d1afe46d6573cd211f268f4d81fcf99360ec5f74af4ef6a`. **Treat
the timings as exploratory**, for the reasons given there.

Every launch agreed on stdout, stderr, status and files, in all four operations
and all four lifecycle probes, and every cache check held. Medians of six
launches per mode, CPU ms, then wall ms, then peak RSS MiB:

| Operation | Rust cold | Rust warm | ZXSH uncached | ZXSH fill | ZXSH warm, verified |
| --- | ---: | ---: | ---: | ---: | ---: |
| Repomod workflows | 2885 / 2853 / 541 | 130 / 130 / 30 | 691 / 711 / 211 | 726 / 740 / 220 | 128 / 129 / 45 |
| Repomod language tags | 3314 / 3277 / 545 | 179 / 179 / 45 | 754 / 768 / 211 | 788 / 802 / 220 | 190 / 192 / 45 |
| Buildlib paths | 18.0 / 18.2 / 29 | 5.5 / 5.6 / ≤23 | 5.7 / 6.0 / ≤23 | 14.9 / 15.3 / ≤23 | 2.3 / 2.5 / ≤23 |
| Buildlib failed job | 16.7 / 16.8 / 29 | 5.0 / 5.1 / ≤23 | 5.1 / 5.3 / ≤23 | 14.3 / 14.5 / ≤23 | 2.0 / 2.2 / ≤23 |

Median paired CPU ratio, ZXSH over Rust, at `1ba31e44` and then at `b59c8892`
(range). Below 1, ZXSH uses less:

| Operation | Uncached / cold | Fill / cold | Uncached / warm | Warm / warm |
| --- | ---: | ---: | ---: | ---: |
| Repomod workflows | 0.30 → 0.24 (0.22–0.26) | 0.43 → 0.25 (0.24–0.26) | 5.84 → 5.39 (4.81–5.93) | 1.34 → 0.99 (0.88–1.13) |
| Repomod language tags | 0.27 → 0.23 (0.21–0.23) | 0.38 → 0.24 (0.22–0.25) | 4.63 → 4.15 (3.06–4.54) | 1.29 → 1.09 (0.77–1.13) |
| Buildlib paths | 0.36 → 0.32 (0.28–0.39) | 16.3 → 0.83 (0.78–0.93) | 1.18 → 1.05 (0.91–1.24) | 0.52 → 0.41 (0.39–0.50) |
| Buildlib failed job | 0.33 → 0.31 (0.28–0.32) | 16.1 → 0.85 (0.80–0.89) | 1.14 → 1.04 (0.92–1.12) | 0.48 → 0.40 (0.37–0.40) |
| All four, summed | 0.28 → 0.23 (0.23–0.24) | 0.50 → 0.25 (0.23–0.26) | 4.96 → 4.45 (3.84–4.98) | 1.26 → 1.01 (0.84–1.05) |

Summed, warm ZXSH and warm Rust are level: the range crosses 1, and the second
run gave 1.00. Operations per CPU-second across the four were 0.64 for Rust
cold, 11.97 for Rust warm, 2.75 for ZXSH uncached, 2.59 while filling and 12.42
warm. Prepared files are the size they were at `1ba31e44`.

**Where ZXSH time goes.** In the profiled warm workflows launches, verification
took 58 of 129 ms CPU, reading, decoding and validating the entry 39 ms (105
before #92), and evaluation 32 ms. Uncached, type checking took 287 of 692 ms
(416 of 888 before) and stays the largest stage.

**Lifecycle probes.** Median CPU ms, Rust / ZXSH uncached: ready 61.1 / 17.3,
exit 7 59.7 / 17.0, timeout 84.6 / 43.5, SIGTERM 60.9 / 18.5. No live
descendants remained in any probe.

**Repeatability.** An identical second run also passed. Its Repomod ratios were
within 6% of these, its summed ratios within 4% and its Buildlib ratios within
14%.

**Limits.** Those listed for `773bf4f6` below apply, except that this
candidate includes #81 and #92. The selection receipt is qualifying with 6,019
matches, no difference and one case that needs macOS.

Local runs `zxsh-fleet-xk2jx3u7` (figures above) and `zxsh-fleet-2_by9sgr`
recorded 264 samples each. SHA-256 of their `samples.jsonl` files:
`48148f261797b3e940781774e7a7d4052c99a28d8761edbdaa225c0edf7bb273` and
`be24c33dce0fd7e96d282e078fa18c2315ab99671dc448cb7dd2bb69c4ec99a4`.

### Cache modes after the verifier speedups, 2026-12-22

The same runner, Rust binary, inputs and guest as in the next section, with the
ZXSH that Linux selection receipt `20261222T150412Z-selection-18051` names:
ReleaseSafe `1ba31e44`, 72,408,256 bytes, SHA-256
`cedd9dbf35a2cd5fb9c00c1dba3e00fecfa317229145116bfd4a80d2893f9a58`. **Treat
the timings as exploratory** for the reasons given there.

Every launch agreed on stdout, stderr, status and files, in all four operations
and all four lifecycle probes, and every cache check held. Medians of six
launches per mode, CPU ms, then wall ms, then peak RSS MiB:

| Operation | Rust cold | Rust warm | ZXSH uncached | ZXSH fill | ZXSH warm, verified |
| --- | ---: | ---: | ---: | ---: | ---: |
| Repomod workflows | 3012 / 2981 / 542 | 154 / 155 / 30 | 895 / 916 / 244 | 1289 / 1311 / 252 | 207 / 207 / 45 |
| Repomod language tags | 3507 / 3483 / 545 | 208 / 208 / 45 | 962 / 980 / 244 | 1353 / 1370 / 252 | 266 / 268 / 45 |
| Buildlib paths | 19.1 / 19.2 / 29 | 5.7 / 5.8 / ≤23 | 6.8 / 7.1 / ≤23 | 310 / 311 / ≤23 | 3.0 / 3.4 / ≤23 |
| Buildlib failed job | 19.3 / 19.5 / 29 | 5.6 / 5.7 / ≤23 | 6.4 / 6.6 / ≤23 | 311 / 312 / ≤23 | 2.6 / 3.0 / ≤23 |

Median paired CPU ratio, ZXSH over Rust, at `773bf4f6` and then at `1ba31e44`
(range). Below 1, ZXSH uses less:

| Operation | Uncached / cold | Fill / cold | Uncached / warm | Warm / warm |
| --- | ---: | ---: | ---: | ---: |
| Repomod workflows | 0.43 → 0.30 (0.29–0.30) | 0.55 → 0.43 (0.42–0.44) | 8.28 → 5.84 (4.34–5.91) | 3.20 → 1.34 (1.00–1.40) |
| Repomod language tags | 0.38 → 0.27 (0.26–0.28) | 0.50 → 0.38 (0.37–0.39) | 6.32 → 4.63 (4.39–4.74) | 2.62 → 1.29 (1.22–1.34) |
| Buildlib paths | 0.40 → 0.36 (0.33–0.37) | 16.1 → 16.3 (15.7–16.6) | 1.32 → 1.18 (1.14–1.25) | 0.73 → 0.52 (0.50–0.56) |
| Buildlib failed job | 0.41 → 0.33 (0.24–0.36) | 16.7 → 16.1 (12.4–16.7) | 1.33 → 1.14 (1.06–1.21) | 0.83 → 0.48 (0.45–0.56) |
| All four, summed | 0.40 → 0.28 (0.28–0.29) | 0.61 → 0.50 (0.49–0.50) | 6.95 → 4.96 (4.42–5.06) | 2.81 → 1.26 (1.13–1.32) |

Operations per CPU-second across the four were 0.61 for Rust cold, 10.43 for
Rust warm, 2.14 for ZXSH uncached, 1.23 while filling and 8.33 warm. Prepared
files take the space they did before, to within 25 KB.

**Where ZXSH time goes.** In the profiled warm workflows launches, verification
took 65 of 203 ms CPU (330 of 473 before), reading, decoding and validating the
entry 105 ms, and evaluation 32 ms. Uncached, verification took 68 of 888 ms,
and type checking is now the largest stage at 416 ms. RSS stood at 236 MiB both
after lowering and after verification.

**Lifecycle probes.** Median CPU ms, Rust / ZXSH uncached: ready 65.9 / 20.8,
exit 7 64.1 / 20.2, timeout 83.5 / 43.2, SIGTERM 68.1 / 22.9. No live
descendants remained in any probe.

**Repeatability.** An identical second run also passed. Its Repomod ratios were
within 2% of these and its summed ratios within 3%. The Buildlib ratios moved
up to 17% and raw Buildlib CPU up to 35%, so small differences there mean
little.

**Limits.** Those of the next section apply, except that this candidate
includes #81. It predates the cheaper executable digest of #92, so filling still
costs about 300 ms extra here. The selection receipt is qualifying with 6,018
matches, one difference and one case that needs macOS. The difference is
`local/bpoz246-request-local-failures`, an error-wording gap seen on hosts
without IPv6, which does not run these workloads.

Local runs `zxsh-fleet-k8pis59n` (figures above) and `zxsh-fleet-vrmy0670`
recorded 264 samples each. SHA-256 of their `samples.jsonl` files:
`39ca67eefc0d811069244921cf0e7c758d37f773d7e82b544b3984df073772e6` and
`e2f4f50ea9f1b04aeea0630b75fcc9742892f82e122005427f6c9e178b396f8c`.

### Executable digest in the cache, 2026-12-22

Before #92, the first launch with a new cache directory took one SHA-256 of the
whole executable. #92 digests only the bytes that the kernel loads, with BLAKE3.
CPU ms on the same guest for a build of `1ba31e44` and the same tree with that
change, exploratory:

| Script | Uncached | Fill, new directory | Verified hit | Hits to repay that fill |
| --- | ---: | ---: | ---: | ---: |
| One line | 1.46 → 1.36 | 304.4 → 12.0 | 1.18 → 1.07 | 1,086 → 38 |
| Buildlib CI filter | 6.54 → 6.46 | 310.5 → 17.4 | 2.92 → 2.39 | 84 → 3 |
| Buildlib `--help` | 19.3 → 17.9 | 325.7 → 29.4 | 6.12 → 4.18 | 24 → 1 |
| Repomod language tags | 955 → 970 | 1347.7 → 1012.7 | 266.6 → 205.9 | 1 → 1 |

Once a directory holds the executable's record, filling costs only the store,
and one hit repays it for each of these scripts.

### Cache modes against production Rust, 2026-12-22

Runner `a9058cd6` compared Rust dist `6aa5a740` with the ZXSH that Linux
selection receipt `20261222T035245Z-selection-13465` names, on Stuff `3bc0b34c`
and Buildlib `57aabfcf`. **Treat the timings as exploratory.** They come from a
shared 4-vCPU KVM guest (Xeon, 2.1 GHz), quiet before and after each run.

| Interpreter | Bytes | SHA-256 |
| --- | ---: | --- |
| Rust dist `6aa5a740` | 31,893,848 | `e0eaf943cd59ef8fedb92adb1567badff324847d0c83a87ac383a12f602ca294` |
| ZXSH ReleaseSafe `773bf4f6` | 70,571,112 | `6eda5dab5ee26671e805d102f31c61b9b6645d2f0e56b6f130ee5536b5e4233e` |

Every launch agreed on stdout, stderr, status and files, in all four operations
and all four lifecycle probes, and every cache check held. Medians of six
launches per mode, CPU ms, then wall ms, then peak RSS MiB:

| Operation | Rust cold | Rust warm | ZXSH uncached | ZXSH fill | ZXSH warm, verified |
| --- | ---: | ---: | ---: | ---: | ---: |
| Repomod workflows | 2953 / 2941 / 535 | 151 / 151 / 30 | 1254 / 1283 / 478 | 1626 / 1657 / 492 | 483 / 488 / 178 |
| Repomod language tags | 3383 / 3367 / 511 | 206 / 208 / 45 | 1309 / 1335 / 478 | 1697 / 1728 / 492 | 540 / 545 / 178 |
| Buildlib paths | 19.1 / 19.4 / 29 | 5.8 / 6.0 / ≤23 | 7.6 / 8.1 / ≤23 | 306 / 308 / ≤23 | 4.2 / 4.7 / ≤23 |
| Buildlib failed job | 18.4 / 18.6 / 29 | 5.6 / 5.8 / ≤23 | 7.5 / 7.8 / ≤23 | 306 / 308 / ≤23 | 4.6 / 5.2 / ≤23 |

Median paired CPU ratio, ZXSH over Rust (range). Below 1, ZXSH uses less:

| Operation | Uncached / cold | Fill / cold | Uncached / warm | Warm / warm |
| --- | ---: | ---: | ---: | ---: |
| Repomod workflows | 0.43 (0.41–0.43) | 0.55 (0.54–0.56) | 8.28 (8.22–8.50) | 3.20 (3.10–3.29) |
| Repomod language tags | 0.38 (0.37–0.39) | 0.50 (0.48–0.50) | 6.32 (6.28–6.43) | 2.62 (2.58–2.66) |
| Buildlib paths | 0.40 (0.38–0.43) | 16.1 (15.4–17.3) | 1.32 (1.28–1.37) | 0.73 (0.69–0.88) |
| Buildlib failed job | 0.41 (0.38–0.44) | 16.7 (16.0–17.0) | 1.33 (1.25–1.52) | 0.83 (0.65–1.05) |
| All four, summed | 0.40 (0.40–0.41) | 0.61 (0.60–0.62) | 6.95 (6.92–7.08) | 2.81 (2.73–2.84) |

Operations per CPU-second across the four were 0.62 for Rust cold, 10.83 for
Rust warm, 1.55 for ZXSH uncached, 1.02 while filling and 3.87 warm. Prepared
files took 1.91, 9.83 and 0.12 MB in Rust for workflows, language tags and each
Buildlib operation, against 14.85, 14.85 and 0.10 MB in ZXSH.

**Where ZXSH time goes.** In the profiled warm workflows launches, verification
took 330 of 473 ms CPU, reading, decoding and validating the entry 107 ms, and
evaluation 33 ms. Uncached, verification took 336 of 1,233 ms. RSS stood at
337 MiB after lowering and 476 MiB after verification. Filling costs about
300 ms extra even for a one-file script, which matches one SHA-256 of the
70 MB executable for each new cache directory.

**Lifecycle probes.** Median CPU ms, Rust / ZXSH uncached: ready 65.0 / 24.5,
exit 7 64.6 / 24.7, timeout 82.1 / 50.7, SIGTERM 63.2 / 24.7. No live
descendants remained in any probe.

**Repeatability.** An identical second run also passed. Its Repomod and summed
ratios were within 3% of these. The Buildlib ratios moved up to 16%, so small
differences there mean little. Raw CPU medians moved about 4% on Repomod and
12% on Buildlib at most.

**Limits.**

- The guest shares its host, so absolute times and small gains need an
  uncontended machine.
- Both are built for x86-64-v3, as each is configured today. ZXSH also uses AES,
  PCLMUL and ADX. The effect of those is unmeasured.
- The Rust binary links stock musl, as this comparison requires. Shipped Rust
  releases at this revision link Crabc by default.
- ≤23 marks readings at the launcher's own peak. They bound interpreter memory
  but cannot rank it.
- The candidate predates the cache fixes in #81.
- The selection receipt is qualifying with 6,017 matches, two differences and
  one case that this host cannot run. The two are `local/bpoz224-wait-list`, a
  timing race that matched when rerun alone, and
  `local/bpoz246-request-local-failures`, an error-wording gap seen on hosts
  without IPv6. Neither case runs these workloads.

Local runs `zxsh-fleet-h6uxy38n` (figures above) and `zxsh-fleet-zlg2h8b_`
recorded 264 samples each. SHA-256 of their `samples.jsonl` files:
`e1f38210cb6dac1d0342b7c183a5020040d4cd2e0bcef9f21f2a78f650df6943` and
`143bdcf904d2df42425a1d6d7232d6ab7ae88a4dd95a160ac90fefcb19981e7b`.

### Published Linux trial against production Rust

On 2026-12-20 the [downloaded `9a0a858d` archive](https://github.com/joshuarli/big-pile-of-zig/releases/tag/zxsh-experimental-9a0a858d627011bbd96df8a595be11d6c3b16256)
ran the same four operations as Rust dist `6aa5a740` on the same archived
inputs as the repeated baseline below. Six independent homes per tool and
operation each saw a cold launch, a proof promotion and a third launch.
The Rust receipts confirmed 24 cold fills, 24 promotions and 24 trusted hits.
ZXSH used no prepared cache. All 72 pairs agreed. Another 24 pairs agreed
on Buildlib readiness, exit 7, timeout and SIGTERM, with no live descendants.

Median CPU milliseconds and peak RSS MiB show Rust / ZXSH. Cold means an
empty prepared cache. The OS page cache was left intact.

| Operation | Cold CPU | Warm CPU | Cold RSS | Warm RSS |
| --- | ---: | ---: | ---: | ---: |
| Repomod workflows | 1354.06 / 735.80 | 77.18 / 730.14 | 534.37 / 476.10 | 28.44 / 476.26 |
| Repomod language tags | 1616.38 / 755.72 | 102.30 / 764.19 | 537.76 / 475.66 | 45.81 / 476.10 |
| Buildlib paths | 9.23 / 4.30 | 2.72 / 4.32 | 27.40 / 21.21 | 21.21 / 21.21 |
| Buildlib failed job | 9.17 / 4.32 | 2.63 / 4.39 | 27.05 / 21.21 | 21.21 / 21.21 |

Across 24 operations per state, Rust / ZXSH completed 1.33 / 2.66 operations
per CPU-second cold and 21.53 / 2.66 warm. Observed wall rates were
1.34 / 2.66 and 21.42 / 2.65 operations per second. The executable sizes
were 31,893,720 / 69,615,240 bytes. The two Repomod operations accounted
for over 99% of ZXSH CPU time. In a separate busy-host probe, six
`zxsht check` invocations on the Repomod CLI alone used 741–766 ms CPU
and 472–474 MiB peak RSS. Empty script launches took under 1 ms CPU.
Preparing the large import closure merits investigation before execution
optimization. The check probe is a proxy and cannot apportion allocations
among compiler stages. Small RSS readings include the launcher's peak.

### Exploratory preparation attribution and verified-cache probe (2026-12-21)

On 2026-12-21 an exploratory five-repetition probe ran on a non-`adx` Linux
x86-64 devbox using Stuff `3bc0b34c` and Buildlib `57aabfcf`, comparing ZXSH
ReleaseSafe at `02cd64c7c` (PR #77, opt-in `ZXSHPR03` prepared cache with
mandatory independent `verify.verify` on every hit) against the retained Rust
`6aa5a740` **verification** binary (the same `58,938,288`-byte binary used in
the cold baseline below, not the `31,893,720`-byte Rust `dist` binary used in
the published trial above; Rust verification is substantially slower than Rust
dist). These devbox observations do not replace an uncontended native host
comparison against production Rust `dist`.

| Interpreter | Bytes | SHA-256 |
| --- | ---: | --- |
| Rust verification `6aa5a740` | 58,938,288 | `3287e6b162d311e256074773ef5e2ba5c9d9f39dbeb1839d8ee1c9f248583e34` |
| ZXSH ReleaseSafe `02cd64c7c` (`-Dcpu=native`) | 70,610,712 | `1d397deb37257e152cde763f97a89e4941b4408429eb986c86e28da5493895b8` |

All four operations agreed on stdout, stderr and exit status across Rust
verification, ZXSH default (`XSH_PREPARED_CACHE` unset, `cache_status=disabled`),
and ZXSH opt-in cached (`XSH_PREPARED_CACHE=on`, cold fill + five warm verified
hits). Median CPU ms / peak RSS MiB:

| Operation | Rust verif cold | Rust verif warm | ZXSH uncached | ZXSH warm (mandatory verify) |
| --- | ---: | ---: | ---: | ---: |
| Repomod `workflows` | 5541.7 / 541.4 | 278.6 / 33.2 | 1993.5 / 476.0 | 729.7 / 176.5 |
| Repomod `languages` | 5868.2 / 516.7 | 379.3 / 46.6 | 2080.8 / 476.5 | 860.4 / 176.4 |
| Buildlib `paths` | 80.7 / 33.1 | 11.1 / 20.9 | 12.0 / 12.5 | 6.7 / 12.5 |
| Buildlib `aggregate` | 79.2 / 33.1 | 11.0 / 21.3 | 11.8 / 12.5 | 6.0 / 12.5 |

Separated per-stage medians from `ZXSH_PREP_PROFILE_FILE` on Repomod (220 files,
2,711,816 source bytes, 198,957 exprs, 3,251 funcs, 326,500 IR insts) and
Buildlib (1 file, 23,184 source bytes, 1,007 exprs, 39 funcs, 1,930 IR insts):

- **Repomod `workflows` uncached:** `discover_load` 157.0 ms, `parse` 367.9 ms,
  `check` 635.2 ms, `lower` 191.4 ms, `verify` 513.1 ms, `eval` 68.6 ms. Peak
  RSS progression: `after_load` 204.4 MiB, `after_check` 272.0 MiB, `after_lower`
  335.3 MiB, `after_verify` 474.0 MiB (+138.7 MiB), `after_eval` 475.9 MiB.
- **Repomod `workflows` warm verified (`XSH_PREPARED_CACHE=on`):** `cache_read`
  86.3 ms, `cache_decode` 43.7 ms, `cache_validate` 15.9 ms, **`verify` 501.2 ms**,
  `eval` 65.2 ms. (`languages`: `cache_read` 86.1 ms, `cache_decode` 43.6 ms,
  `cache_validate` 15.8 ms, **`verify` 509.4 ms**, `eval` 189.7 ms.)
- **Buildlib `paths` / `aggregate` warm verified:** `cache_read` 0.61 / 0.57 ms,
  `cache_decode` 0.30 / 0.31 ms, `cache_validate` 0.05 / 0.05 ms, `verify`
  2.26 / 2.18 ms, `eval` 0.85 / 0.32 ms. Cold-fill runs in a fresh `$HOME` pay a
  one-time ~350 ms SHA-256 of the `zxsh` executable to populate `.exe-id-v1`.

**Takeaway:** Mandatory independent `verify.verify` accounts for **68.7% of warm
CPU** (501.2 ms of 729.7 ms on `workflows`) and **~139 MiB of the 176.5 MiB warm
RSS** on Repomod. Optimizing `verify.verify` CPU and memory footprint directly
improves both cold and warm verified execution without compromising the
verified-IR load boundary.

### Repeated process baseline

On 2026-12-20 runner `933058e1` used Stuff `3bc0b34c` and Buildlib `57aabfcf`.
All 32 pairs agreed, including the eight setup pairs. All 24 measured Rust
processes reported trusted hits. ZXSH wrote no prepared files.

| Interpreter | Bytes | SHA-256 |
| --- | ---: | --- |
| Rust dist `6aa5a740` | 31,893,720 | `ba0864278d8b3cf0c172eaa71455e6bb598548827221e74d14a691ec0bec1711` |
| ZXSH ReleaseSafe `ac6f0b0a` | 69,594,464 | `7ad1354a0a934a1ac1d7f22ddfa30ab1eb0bbb1104d85b0ad84637f722872e65` |

Median CPU and peak RSS are Rust / ZXSH. Ratios give paired ZXSH CPU divided
by Rust CPU. The identical small RSS readings can reflect the Python launcher
before exec and cannot establish equal interpreter memory use.

| Operation | CPU ms | RSS MiB | Median ratio (range) | Rust cache bytes |
| --- | ---: | ---: | ---: | ---: |
| Repomod workflow inventory | 85.52 / 828.86 | 23.89 / 472.78 | 9.71 (9.55–10.16) | 2,023,004 |
| Repomod language tags | 113.52 / 840.36 | 41.14 / 473.28 | 7.39 (7.23–7.64) | 9,946,839 |
| Buildlib path selection | 3.17 / 4.87 | 21.82 / 21.82 | 1.58 (1.31–1.66) | 117,577 |
| Buildlib failed job | 3.50 / 4.92 | 21.82 / 21.82 | 1.47 (1.23–1.52) | 117,577 |

ZXSH used **8.21× the CPU** across the four operations (paired range
8.00–8.36). Rust completed 19.49 operations per CPU-second and ZXSH 2.37.
Observed wall rates were 14.11 and 2.33 operations per second respectively.
Host contention leaves absolute throughput undecided. The workload and Rust
profile also differ from the cold baseline, so these runs cannot isolate the
effect of caching alone.

Local run `zxsh-fleet-rk9brq81` used selection `20261220T100605Z-selection-626859`.
SHA-256 of its 64-row `samples.jsonl` was
`b9865f1f9c734e70c02530243efb0b262a3147b31e6da01f0639a7a982bff0fd`.

## Cold process baseline

On 2026-12-20 runner `fc63d0fe` used Stuff `3bc0b34c` and Buildlib
`57aabfcf` with these x86_64 Linux musl artifacts.

| Interpreter | Bytes | SHA-256 |
| --- | ---: | --- |
| Rust verification `6aa5a740` | 58,938,288 | `3287e6b162d311e256074773ef5e2ba5c9d9f39dbeb1839d8ee1c9f248583e34` |
| ZXSH ReleaseSafe `a346ecd4` | 69,544,136 | `7ce7d560e2c4fb834af745e66ceb566a1ccc09d6bddd483b3afcb0f86d9f7626` |

Six pairs per case alternate launch order. CPU is median user plus system time
including waited-for children. RSS is the median largest individual process
peak from Linux wait4. Cache counts logical prepared-file bytes. Columns give
Rust / ZXSH. The ratio is median paired ZXSH CPU divided by Rust CPU with the
observed range. The busy host precludes an absolute latency claim.

| Case | CPU ms | RSS MiB | CPU ratio (range) | Cache bytes |
| --- | ---: | ---: | ---: | ---: |
| Repomod ninja | 2018.7 / 962.9 | 479.5 / 508.7 | 0.477 (0.457–0.486) | 1966573 / 0 |
| Missing tool | 2151.6 / 1018.7 | 537.1 / 498.9 | 0.472 (0.435–0.502) | 1966573 / 0 |
| PR titles | 2333.8 / 1618.7 | 479.9 / 493.3 | 0.690 (0.625–0.820) | 2001518 / 0 |
| Buildlib ready | 84.9 / 23.2 | 38.2 / 21.5 | 0.272 (0.239–0.297) | 369994 / 0 |
| Child exit 7 | 90.5 / 24.4 | 38.3 / 21.5 | 0.277 (0.262–0.351) | 369994 / 0 |
| Timeout | 91.3 / 28.4 | 38.3 / 21.5 | 0.314 (0.279–0.354) | 369994 / 0 |
| SIGTERM | 66.6 / 19.7 | 38.5 / 21.5 | 0.299 (0.286–0.308) | 369994 / 0 |

All 42 pairs agreed on exit and stderr. Repomod stdout matched byte for byte
for the Gluon producer, missing tool (empty list, status 1) and 32 violations
from 64 PR titles (4,894 input bytes). Buildlib JSON matched after validating
and removing timestamp, duration and isolated cwd. Its one shell check passed
with the selected environment and closed input, failed on exit 7 without
leaking child output, and timed out at one second. Both failure reports exited
1. Sending SIGTERM after the shell launched a sleeper produced the interruption
diagnostic, empty stdout and signal death. The Linux subreaper found no live
descendants after a 100 ms grace period. Rust wrote prepared files under
`~/.cache/xsh/prepared`. ZXSH used more peak memory on ninja and titles.

Local run `zxsh-fleet-81690zmw` recorded 84 samples. SHA-256 of `samples.jsonl`
was `c0f9e5011453388a609d6d987bcbf817ae12f5dcfe5c697c04265020cfeb2d99`.

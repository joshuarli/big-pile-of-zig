# Bun supplement

A bounded supplement to the XSH prerequisite campaign (`docs/roadmap.md`). It
improves three existing BPOZ paths that XSH at baseline
`88c37ad65c5261e6b0ca11ace62347496119a425` depends on, using frozen Bun Zig
source and tests where they fit, and adds SQLite as an optional library. It
does not move the XSH baseline, change the toolchain (Zig 0.17.1), add a
runtime besides `zio`, or grant XSH readiness, native-platform qualification
or crypto production approval. SQLite is not part of any XSH milestone
closure or contract count.

Starting revision `e7e91054`. Native host: macOS 27.2 arm64. Linux evidence
comes from the OrbStack `linux/arm64` Alpine container (kernel 7.2.12), which
`docs/testing.md` classifies as native; no Linux x86_64 or bare-metal Linux
host was available, so those targets are not run. Pre-existing failures in
the affected lanes: none (process 29, extract 7, rootfs 27 tests passed).

## Donor

Bun `bun-v1.2.23`, commit `cf1367137da5775dc23cb57f0e4071776e1ff90f` (a
lightweight tag on that commit). No Bun source is imported: every Bun file is
a design reference or a test-scenario donor, so no Bun code or notice ships.
Bun is now retired as a donor. Its useful scenarios are translated into BPOZ
tests (see [Test mining](#test-mining)), and the local snapshot and runtime
were deleted afterwards. A future question about a Bun file can refetch it
from that commit; nothing in BPOZ depends on it. Original tests were run
with the official `bun-darwin-aarch64` 1.2.23 release (SHA-256
`22f5fa3f…c9005`) against the snapshot's `test/harness.ts`:

| Original Bun test | Result |
| --- | --- |
| `test/js/bun/sqlite/sqlite.test.js` | 69 pass, 1 skip, 0 fail |
| `test/js/bun/spawn/spawn-stdin-readable-stream-edge-cases.test.ts` | 12 pass, 1 todo |
| `test/js/bun/spawn/spawn-streaming-stdin.test.ts` | 1 pass |
| `test/js/bun/spawn/spawn-maxbuf.test.ts` | not run: needs Node's `test/common` harness |

These results describe Bun, not BPOZ. The adapted scenarios are Zig tests
run through `./zig`, listed per row below.

## Decisions

Each row reads: existing XSH behavior and origin → BPOZ implementation →
defect or cost → Bun candidate → decision → proof.

| Area | XSH behavior | BPOZ before | Defect or cost | Bun candidate | Decision | Proof |
| --- | --- | --- | --- | --- | --- | --- |
| Process exchange | Command input is materialized `Bytes`, written in 64 KiB nonblocking chunks; EPIPE abandons input silently; capture grows from 8 KiB and flags the limit only past it (`src/runtime/process.rs`) | `collect`: OS writer thread with 1 ms nanosleep retries, 1 ms `Io.sleep` drain polling, `max_bytes + 1` preallocated per stream | 64 concurrent `output()` peaked at ~1 GiB live; exactly `max_bytes` reported truncated | `src/io/PipeReader.zig`, `PipeWriter.zig`, `MaxBuf.zig`: reference only (Bun allocators, pollers, fatal OOM). `spawn/` edge cases: test scenarios | Rewritten on one `std.Io.Batch` with the absolute deadline; capture grows on demand; strict limit (BPOZ-92) | `libs/process/tests/exchange_readiness.zig`; bench in commit `36b520f6`: cat 1 MiB ×16 wall 568–681 → 289–299 ms, peak 256 → 32 MiB |
| Process stdin streaming | None: input is always `Bytes` | Slice API | None | Readable-stream stdin, source failure after a prefix | Rejected: no XSH behavior to serve | — |
| Process limits and timeout | Kill group on capture limit and on timeout | Report truncation and `timed_out`; caller escalates | Documented difference | `spawn-maxbuf` kill policy | Rejected: a capture timeout must not gain a kill policy by default. XSH's own policy later became the opt-in `Enforcement.kill_group` | README difference list |
| EPIPE on input | Abandoned without error | Same | None | `PipeWriter` maps EPIPE to completion | Already covered; kept because XSH does the same | `a child that exits after reading a prefix…` |
| Archive input | Path, `Bytes` and `Stream[Bytes]` read incrementally (`module_archive.rs`, `xsh-archive/src/input.rs`) | `extract(archive: []const u8)` over a reader-based core | Path and stream archives had to be read whole first | `ThreadSafeStreamBuffer.zig`, `FileSink.zig`, `Decompressor.zig`: reference only (JSC, refcounts) | `extractFrom(*Io.Reader)`; slice API is a wrapper (BPOZ-93) | `libs/extract/tests/stream_test.zig`, M2 and M3 consumers |
| Extraction retention | Budgets on output, entry size, entries | TAR reader on the extraction arena; `workspace_bytes` reserved, uncharged | PAX buffers retained per entry: 6570 B/entry at 4 KiB PAX | — | Reader on a workspace-charging allocator; fixed scratch charged (BPOZ-93) | 302 B/entry after; arena control fails the test |
| Linux file copy | Reflink, then `copy_file_range` per data extent, then 64 KiB pread/pwrite (`fs/prims.rs`, `xsh-root/src/transfer/linux.rs`) | 64 KiB positional buffered copy only | Extra user copies; no reflink | `src/copy_file.zig`: reference. Its global disable after any failure, implicit file offsets and restart from zero are not copied | Per-extent `copy_file_range` with explicit offsets, per-transfer fallback, ENOSYS kernel-wide (BPOZ-94) | `libs/rootfs/tests/transfer_test.zig`; Linux bench 2.6 vs ~58 ms (256 MiB, reflinking store), equal on tmpfs |
| Copy offsets | — | `sparse.capture` left the source file position at its last probe | Source offset not preserved | — | Position restored | default-path test asserts unmoved positions |
| Reflink, sendfile | Reflink first on Linux | — | — | `ioctl_ficlone`, `sendfile` | Deferred: `copy_file_range` reflinks on Btrfs; sendfile unused by XSH | — |
| HTTP body, codecs, digest | — | — | No demonstrated defect beyond the extraction path | `AsyncHTTP.zig`, `test/js/web/fetch/` | Not changed; the M3 consumer streams an h2 body through a hashing reader into `extractFrom` | M3 gate |
| SQLite (new capability) | None in XSH | None | — | Bun's binding is C++/JSC glue: rejected. `test/js/bun/sqlite/`: test scenarios | `libs/sqlite` over `vendor/sqlite3` 3.54.1 (BPOZ-95) | `libs/sqlite/tests/connection.zig`, `tests/consumer/sqlite` |

## SQLite

Engine: official amalgamation 3.54.1, SHA3-256 `92281c86…df28e30`, recorded in
`provenance.json` `third_party_inputs` as `sqlite`; unmodified in
`vendor/sqlite3/src`. It lives in `vendor/sqlite3` rather than
`vendor/sqlite` because exported package names are directory names and
`libs/sqlite` owns `sqlite`. Wrapper donors: `karlseguin/zqlite.zig`
`4fcb7569` was a design reference only (it closes with `sqlite3_close_v2`,
discards rollback errors and bundles a second `sqlite3.c`);
`vrischmann/zig-sqlite` `1eba1e49` was rejected (8k lines, a fetched
translate-c package, its own SQLite 3.49.2). The wrapper is new code; its
contract, runtime and filesystem boundaries are in `libs/sqlite/README.md`.

Export cost on macOS arm64 (`./zig build export-check`): the `sqlite` plus
`sqlite3` closure is 11 files, 10104 KiB; the consumer that persists,
iterates, rolls back and reopens is 2.1 MB in ReleaseSafe and 1.0 MB in
ReleaseSmall. The unrelated leaf consumers acquire neither package and their
binaries contain no `sqlite3_open_v2`.

## Test mining

A second pass checked every suite from that commit that overlaps a BPOZ library:

- Bun's tests in `test/js/bun/{spawn,glob,patch,ini,yaml,resolve/toml,http,websocket}`;
- Bun's tests in `test/js/web/{fetch,websocket,encoding}` and `test/js/node/{fs,child_process,zlib}`;
- Node's own `test/js/node/test/parallel/test-{fs,child-process,zlib,http-client,http-parser,http2-client}-*`.

Each scenario was compared with the library's README contract and its
existing tests. A scenario was kept only if it was uncovered and in contract.
Probes ran under a leak-checking allocator and a lowered descriptor limit.
Where XSH defines the behavior, the outcome was checked against XSH
`88c37ad` with `scripts/xsh-oracle.sh`'s baseline binary, not against Bun.

| Library | Donor scenarios | Result |
| --- | --- | --- |
| `walk` | readdir types and recursion, `readdir-stack-overflow`, glob `scan.test.ts` | Three defects fixed in `69b77f3c`: every entry path, frame path and root name leaked from the caller's allocator; `diagnostic.path` dangled after a stat failure; one descriptor per level failed a 120-deep tree under 128 descriptors. |
| `process` | `test-child-process-reject-null-bytes`, `-emfile`, `-exit-code`, `-exec-timeout-not-expired`, spawn errors | Two defects fixed in `84214bc9`: NUL in argv was silently truncated (XSH refuses `nul-argv`); pre-fork pipe failures reported EPIPE's mapping, so descriptor exhaustion was `SystemResources`. |
| `rootfs` | `test-fs-utimes-y2K38`, `test-fs-stat-date`, copyfile and `cp.test.ts` | No defect. Tests added in `c2065926` for nanosecond and post-2038 timestamps and refusal to replace a hardlink of the source. |
| `patch` | `patch.test.ts` fixtures | No defect; BPOZ and XSH agree. Test added in `4a72af7e` for mismatched hunk counts (refused), an unspaced blank context line (applied) and a CRLF patch (refused). |
| `ini`, `yaml`, `toml` | `ini.test.ts`, `yaml.test.ts`, `toml.test.js` | Nothing kept. Bun follows npm `ini` object building and YAML 1.1 booleans; BPOZ follows XSH's duplicate-key policy and YAML 1.2.2. The remaining cases are in the `toml-test` and yaml-test-suite corpora. |
| `compress`, `encoding` | Node zlib, WHATWG `text-decoder*` | Nothing kept: covered by the 817 compress qualification cases and the WPT and exhaustive differential suites. Node accepts zero bytes after a gzip member; BPOZ's documented contract rejects trailing garbage. |
| `http`, `websocket` | fetch, `bun/http`, Node http client and parser, WebSocket client and server | Nothing kept. Framing, smuggling, chunked, obs-fold, pipelining and mid-body truncation are covered by unit tests, the h1 corpus and fuzzing. Content decoding, UTF-8 validation and permessage-deflate payloads are outside the documented contracts. |

Not mined:

- `test/js/sql`, which needs a live PostgreSQL or MySQL server;
- `test/js/node/tls`, which belongs to crypto qualification (BPOZ-11);
- JS-runtime suites with no BPOZ library: bundler, CSS, shell, FFI, worker threads.

## Not claimed

- Bun code adoption: none; Bun files are references and scenario donors.
- Native Linux x86_64 or bare-metal Linux execution: not run.
- SQLite engine audit, fault injection inside SQLite's VFS or allocator,
  and power-loss durability: not tested.
- XSH readiness and BPOZ-11 crypto production approval: unchanged.

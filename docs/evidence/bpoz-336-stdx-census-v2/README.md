# BPOZ-336 supplemental implementation census and retention decisions

Source pin `fb9bca395a5b28b263c4e8b0976214c1878f8da9`
(the retained BPOZ-336 baseline, same 42,631 physical Zig lines as initial
`571fd77a9d6e25eb8a8044de60928498feee8468` census).
Run the independent, test-only script with the exact source
`libs/stdx` path. It scans 176 Zig files and strictly separates
standalone bench files, source test declarations, bare comments/blank
lines, and residual code. It recognizes all 514 test declarations
at this pin, refuses unmatched test blocks, and ignores braces in
strings and comments. It does not establish linker reachability;
test helpers outside test blocks still count as residual code.
The entire physical-line table sums without overlap.

| Category | Physical lines |
| --- | ---: |
| Outside src (build/tools/examples/etc.) | 3,435 |
| Separate src benchmarks | 3,765 |
| Test declaration blocks inside src | 12,950 |
| Non-test blank/comment lines in non-benchmark src | 8,172 |
| Residual nonblank/noncomment non-test src | 14,309 |
| **Total** | **42,631** |

The 14,309 residual is deliberately an upper bound on implementation
source, not a target to delete. Removing qualification in order to show
an impressive reduction of 42K would be the wrong optimization. The
largest residual modules are:

| Module | Physical source | Test-block lines | Residual |
| --- | ---: | ---: | ---: |
| btree | 2,235 | 364 | 1,303 |
| dotenv | 2,297 | 838 | 1,046 |
| slot_ring | 3,467 | 1,836 | 865 |
| log | 1,907 | 687 | 851 |
| base64 | 1,240 | 154 | 786 |
| time | 1,544 | 519 | 593 |
| bounded_array_hash_map | 1,602 | 744 | 583 |
| hash | 1,137 | 247 | 564 |
| swiss | 1,864 | 993 | 493 |
| ultraloglog | 808 | 184 | 453 |
| heap | 939 | 342 | 395 |

The initial external review enumerated nine pinned public consumers and
310 Zig files; published donor APIs have observable real uses even when
there are no lexical BPOZ-private callers. A supplemental default-branch
code-search pass queried both fleet owners and 20 literal `stdx.*`
names. No additional direct Zig consumer was established outside the
already recorded corpus. The index even failed to return previously
confirmed aliased callers (e.g. z53's heap adapter), so neither zero hits
nor upstream documentation-only hits are evidence an API is unused.

## Retain real semantic/performance responsibilities

- **btree**: actual bencode caller. Pinned std.Treap requires caller-owned
  intrusive nodes, whereas this is a B+tree with owned nodes and byte-prefix
  sorted lookup. No std drop-in.
- **slot_ring/log**: the first includes Linux kernel wake paths, stamp leases
  and both bounded drop protocols; the second is the nonblocking structured
  producer and caller-owned drain layer over it. `std.Io.Queue` and
  `std.log` do not supply that contract. Of their 5,374 physical lines,
  2,523 are explicit test blocks.
- **swiss/ultraloglog**: SIMD grouped probing and byte-register distinct
  sketches are not std hash-map substitutions. Swiss underlies intern
  and has positive algorithm/benchmark evidence, not merely a different name.
- **heap**: size-class and slab allocators already compose std.MemoryPool
  and FixedBufferAllocator. The single-owner Bump arena does not have the
  pinned std.ArenaAllocator contract (that code uses atomics; its individual
  free may rewind the latest allocation, whereas Bump's free is a no-op).
  Existing z53 use of SizeClassPool is already documented.
- **base64, mem, utf8, net, enums, ct**: already documented hot kernels.
  The pinned std scalar backwards search, ordinary base64, state-free UTF-8
  validator, or timing-safe bool interface do not preserve all respective
  throughput, precise-prefix/state or branchless mask contracts. Net
  keeps the separately qualified fast IPv4 parser and canonical error
  fallback. Do not replace these with aliases without paired qualification.
- **bounded_array_hash_map/slot/multi_array**: inline fixed-capacity and
  compact index layout are part of their public API. The first has separate
  inline key/value buffers and a sized probing header (std ArrayHashMap has
  different node/index allocation representation); slot uses caller-owned
  integer handles, not std's intrusive pointer lists. MultiArray reuses a
  shared internal implementation in #215 rather than changing layout.
- **set**, **jsonc**, and **BoundedWriter** already delegate real storage
  or parsing operations to std: set's fixed/growing algebra is single-source,
  JSONC leaves JSON rules/diagnostics to std after offset-preserving scrub,
  and BoundedWriter uses a std.ArrayList while enforcing a hard limit.
  Forcing more wrappers where no algorithm is removed is bookkeeping,
  not subtraction.
- **time/hash/wire/shell/dotenv**: actual callers and encoded/time/dialect
  contracts prevent blanket removals; #215 removes proven duplicate
  internal storage/encoding rules without introducing a graph dependency.
  Avoid cross-package calendar/base64 convergence when acquisition, validity,
  failure or hot-path semantics differ.

## Next real duplicate

At `7abd9d1b394a548e29559d563f3f44bd406c757c`, stdx's priority heap
duplicates pinned std.PriorityQueue's actual sift and mutation implementation.
The source-only candidate `4789de92adea70ceeb54779aaed5488b1210a2c7`
borrows a transient std heap view over the existing embedded buffer, retains
the same public layout, reads the live comparator context and makes capacity
failure nonallocating via std.mem.Allocator.failing. It removes 57 source
lines and no tests. It is **not qualified yet**; exact mixed-operation,
layout, tie order, comparator-observation and matched performance harnesses
are staged at `195cf8896d330b7ec96f0f0ca0d85c91504a9751`, including the
project's existing 256-capacity 32-item push/pop benchmark shape. Promote
only after native musl parity and economics, not on LOC grounds alone.

# BPOZ-336: stdx implementation and consumer census

Scope: BPOZ `571fd77a9d6e25eb8a8044de60928498feee8468` (the campaign's
preflight source pin), pinned Zig 0.17.1.
Physical Zig lines: 42,631 under `libs/stdx`, 39,196 under `libs/stdx/src`.
Counts include tests, blanks, and comments. Count public root module/type
entries separately from their members; the root exports 44. A token pass over
tracked Zig sources recognised direct imports and simple aliases, omitted
comments and quoted strings, and found 18 directly named outside the stdx
package. This is a lower bound on consumers, not a linker reachability proof.
The other 26 root entries have 20,596 own Zig lines, counting each entry's
implementation file and same-named source subdirectory once.

Lexical relative-import closure from the 18 direct roots also reaches
`random` via `Uuid`, and `static_map` via `fmt`/`net`. This excludes the
test-only root reimport in the RapidHash test and includes any other lexical
test imports; individual consumers may instantiate less under Zig's lazy
analysis. The external consumer/export gate deliberately exposes the package
([consumer contract](../consumer-export.md)); BPOZ-private caller absence
alone therefore never authorizes deleting a documented export.

## Directly named roots (18)

| Root | Verified source consumers, including fixtures |
| --- | --- |
| BoundedWriter | ZXSH evaluator |
| Uuid | isolated consumer probe |
| base32 | isolated consumer and e2e |
| base64 | protobuf's published adapter test |
| bounded_array_hash_map | HTTP HPACK/QUIC routes |
| btree | bencode map |
| buffer | bencode scanner and TLS record/handshake code |
| enums | ziglint rule lookup |
| fmt | bencode, HTTP Content-Length, PostgreSQL errors, TLS test literals |
| hash | QUIC connection IDs |
| mem | TLS fixed arrays and backward SIMD byte scan |
| net | HTTP URI and TLS host/IPv4 values |
| posix | gRPC optional fd, HTTP socket options |
| slot | HTTP/2 connection pool and engine |
| stdio | HTTP's curl example; docgen at baseline only |
| time | ZXSH, gRPC, HTTP, M0/M3 consumer qualification |
| utf8 | TOML exact first-invalid-byte diagnostics; WebSocket streaming fixtures |
| wire | PostgreSQL and TLS byte readers/writers |

## Ranked without a direct BPOZ caller (26)

| Module | Own Zig lines | Pinned-stdlib overlap and disposition |
| --- | ---: | --- |
| slot_ring | 3,467 | Retain: Linux bounded slot stamps, drop policies and eventfd/futex wake; std Io.Queue suspends producers when full and does not provide this borrowing/overwrite protocol. |
| dotenv | 2,297 | Retain strict and direnv dialects and published scratch/diagnostics semantics. Replace duplicated internal storage/capacity checks with std.ArrayList bounded operations; no new dependency. Zirenv uses parseExpanded. |
| swiss | 1,998 | Retain: SIMD grouped Swiss control bytes with their own semantics; std hash_map is not this table. Interning uses it internally. |
| log | 1,907 | Retain: standard logFn can carry messages, but std.log does not implement this format/queue/drain/caller-owned ring protocol. |
| heap | 939 | Retain: std MemoryPool/ArenaAllocator overlap by purpose, not the caller-capacity size-class, slab/allocator and bump contracts. z53 uses SizeClassPool. |
| ultraloglog | 808 | Retain specialized cardinality estimator/sketch; no corresponding pinned std implementation established. |
| multi_array | 806 | Retain: std.MultiArrayList has similar field-oriented access but not this inline fixed-capacity representation. |
| shell | 801 | Retain: shell dialect quoting and expansion are not equivalent to passing argv through std.process. Dotenv and zirenv use this code. |
| jsonc | 707 | Retain the small byte-offset-preserving JSONC scrubber; grammar and ordinary JSON failures already delegated to std.json. |
| set | 688 | Retain fixed-capacity/insertion-ordered and growing set contracts; std HashMap is not a drop-in storage/ordering equivalent. |
| priority_queue | 650 | Retain embedded storage and compact index layout; std.PriorityQueue is allocator-backed. A view wrapper must beat—not count as—the current implementation on size and operation parity. |
| ct | 646 | Retain the exported branchless classifications/barrier/mask contracts. No drop-in support claim for std.crypto.timing_safe. |
| prefix_map | 559 | Retain prefix matching; pinned std maps supply exact-key lookup, not this public prefix contract. Zirenv uses Map. |
| json | 504 | Retain bounded Unicode/escape/streaming forms. Already staged one codec shared by runtime and comptime; std.json.Stringify's byte representation and bounds are different. Zirenv uses writeString. |
| lru | 495 | Retain: fixed storage plus precise recency/eviction is not provided by std's base maps. |
| cuckoo | 488 | Retain filter deletion and full-table contract; no pinned std equivalent established. |
| timers | 486 | Retain caller-ticked intrusive timer set; already built on std.Treap. std.Io.Timeout does not provide the same pending-event collection. |
| count_min | 447 | Retain overestimating frequency/merge sketch; no pinned std equivalent established. |
| once | 382 | Retain set-once/take and initialized pointer semantics; some synchronization already delegated to std.Io.Mutex. |
| bloom | 363 | Retain filter sizing/probability contract; storage already uses std.bit_set.Static. |
| sort | 307 | Retain stable scratch-owned radix and nth/selection; pinned std.sort's general sorts/heap/partitionPoint are not substitutes. |
| intern | 236 | Retain chunked ownership and stable u32 ID contract; std string maps are exact keys, not owned interning. BPOZ has a documented ownership-corpus use. |
| static_map | 232 | Retain generic sparse keys, compile-time duplicate rejection and ordered keys/values. Zig StaticStringMap is narrower; assess direct use where string-only callers need only lookup. |
| pages | 162 | Retain Linux reserve/unreserve allocator/protection boundary; std.heap.page_allocator alone is not the same reservation contract. |
| bit_set | 120 | Retain caller-provided run-time bit-set scratch; std static sets size at comptime and dynamic owned sets allocate. z53 uses Scratch. |
| random | 101 | Retain Io-less per-thread platform-backed semantics for Uuid. std.Io.random requires an Io. |

## Direct external witnesses

Read the pinned manifests and source for `mattrobenolt/{zirenv,skink,z53,whodis,etcd-zig}`
and `baskingspot/{ziglint,tls,grpc,websocket}` (310 Zig files in total).
These consumers pin Baskingspot upstream versions, not necessarily BPOZ's
archive. They are positive evidence that seemingly dormant API shapes have
real consumers, not a claim that unindexed BPOZ adopters were enumerated.

- [zirenv main](https://github.com/mattrobenolt/zirenv/blob/a51adcb0899df056ddf7fbc95c4f0c186dfbf325/src/main.zig)
  uses dotenv Entry and parseExpanded and json.writeString.
- [zirenv config](https://github.com/mattrobenolt/zirenv/blob/a51adcb0899df056ddf7fbc95c4f0c186dfbf325/src/Config.zig)
  uses prefix_map.Map, and [its shell adapter](https://github.com/mattrobenolt/zirenv/blob/a51adcb0899df056ddf7fbc95c4f0c186dfbf325/src/shell.zig)
  uses shell quoting and word output.
- [z53 packet cache](https://github.com/mattrobenolt/z53/blob/9fe9b2735d1932c0e48677dd9afb003f6717f82e/src/cache/packets.zig)
  uses heap.SizeClassPool; [its DNS wire name reader](https://github.com/mattrobenolt/z53/blob/9fe9b2735d1932c0e48677dd9afb003f6717f82e/src/wire/name.zig)
  uses bit_set.Scratch.
- [whodis stdio](https://github.com/mattrobenolt/whodis/blob/2261dc6cbd82611dd8db4a1036e2d6dd0e2f6e56/src/stdio.zig)
  uses stdx.stdio, as does zirenv. Removing docgen's eager dependency does not
  authorize deleting that package module.

## First decisions

1. Remove docgen's eager dependency rather than add a shim. It builds and
   tests in a sliced package tree with stdx absent; behavior and artifact
   bytes match the old CLI.
2. Remove stdx JSON's separate compile-time escaping implementation by using
   the existing fixed writer at comptime; full public API remains.
3. Preserve both dotenv grammars and borrowed slices; converge only their
   duplicated bounded-storage machinery on pinned std. Native Linux x86-64
   musl ReleaseSafe candidate passed 75/75 tests, including 49,910 exact
   differential rows across both dialects, storage and expansion.
   Hosted/full-product coverage is separate.
4. Do not change package edges merely to share snippets: the obvious
   cross-package Gregorian conversion repetitions (archive ZIP, protobuf
   WKT, datetime, stdx formatting) and SIMD base64 kernels have different
   acquisition, failure, validity or hot-path contracts. The BPOZ stdx archive
   currently has no non-dev package dependencies. Revisit shared implementations
   only with a simpler dependency story and differential product evidence.

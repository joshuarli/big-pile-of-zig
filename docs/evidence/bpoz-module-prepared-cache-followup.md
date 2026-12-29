# Prepared-module image follow-up — launch scope and proof contract

Isolated source candidate d507673f3c3f4ca64fccfc50a9539283544c62c4.
No compilation or timed product qualification of this candidate has
occurred yet. See bpoz-module-prepared-cache-design.md and the direct
receipt for the original 20-row actual pinned Rust/final600 comparison.

## Pinned oracle environment

Rust b293 runner.rs (2ce33f9b69e001288e0c53640d6798c8e2adda51)
682–685 constructs PreparedCache::from_env once before evaluator startup;
811 retains that cache on the evaluator. prepared_cache.rs
(d4fd3779a2c9350fa86a52e4927a1d23b2eae663), 109–119 reads process
environment; 283–296 accepts an explicit absolute cache setting, rejects
relative ones. lowered_run.rs (8ea8f7abe3d1302860c7573ec509536cf3594121)
8846 uses the established module cache and 8924 copies it into the child.

Two actual single-script runs of the pinned Rust binary
f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc
used the existing checked.xsh/shared.xsh module fixture with this script
(shape shown with private paths normalized):

```xsh
type Checked = module {
  export let value: Int
  export proc doubled() -> Int
}
env ({XSH_PREPARED_CACHE: "CACHE_PATH"}) {
  let checked = module.load(p"MODULE_PATH")?.require(Checked)?
  print f"loaded {checked.value} {checked.doubled()}"
}
```

| Initial process setting | Scoped value | Exit | stdout | stderr | Persistent module image |
| --- | --- | ---: | --- | --- | --- |
| off | absolute inner path | 0 | loaded 42 84\\n | empty | none, inner directory absent |
| absolute outer path | off | 0 | loaded 42 84\\n | empty | exactly one in outer |

Original raw source SHA256 in row order (includes private fixture path):
7234763fb49c2ba28c8b33e41bb2377e1c7ca5419b8fa3d22297f1aecdcb3ed2,
88b99264d931249d227428b665c8a1058ac2bcc6f47ca409143a4319484b0cda.
Second module image SHA256 1bc1a135e36d6c46f033058bdfaa96fb308dfb5afe95c4dd04b13c6ab9b59ae1.
These are actual outcomes, not candidate observations.

Candidate loadChild uses host.env (initial environment), while the
effective XSH_MODULE_PATH is obtained from activeEnv for actual loader
resolution; do not override the launch cache with an in-language overlay.
The root admission excludes test/worker/nested/fake/profiling contexts and
the process-global executable digest is not changed for concurrent workers.

## Key completeness and typed arguments

Exact600 loader.zig (586cf3fa9800fa39591e379b8624d15df79820b0)
defines canonical file identities and every import spelling (25–74);
fingerprint includes file identity/text and all import edges (193–223).
The actual load closure records config files, import alias resolution
and absent probes (482–520, 558–595). Candidate verifies a fresh complete
loader source/manifest/absence snapshot against the existing cache entry,
not merely its name or content hash. The same resolver's earlier absent
candidate and same-text/redirected-alias cases are selected for verification.

check.zig (580f592a825524a534a1ba186b2fe641f71113c6) 1365 reserves
args_global=0, and 2211–2219 creates List[Str] or List[Bytes] from the
inherited module argument mode as the first global. lower.zig
(cfddda53aa6a8bc69f90b593c64299023d1b13da) 87–88,180 carries the global
table, eval.zig 8369 (candidate) reads the same slot. Cache hit must verify
precisely that list item type and no CLI projection. The existing
zxsh/prepared_cache import relationship is already cyclic at declaration
level; the new eval-to-cache entry refers to the compiler type and function.
Actual pinned Zig compile, not source inspection, is required to qualify it.

## Bounded qualification driver

Separate branch proof/bpoz-module-cache-units-d507 at
06c7664f25b459b8318d7af6e267953f24d6e9ac (tree
6d7c4a829081ed22e3b94b5de7e2592f1e5f0d28), changes only apps/zxsh/build.zig
(a79105024a1b949502306c9a557a73a777aa2277); three candidate source blobs
remain exact. This inert target has no prepared executable/test_paths dependency.

Run in an exact clean native Linux x86-64 v3+AES/PCLMUL/ADX environment
with the existing pinned Zig 0.17.1:
```sh
cd apps/zxsh
../../zig build test-module-cache-units -Dtarget=x86_64-linux-musl \
  -Doptimize=ReleaseSafe -Dnative-tests=false \
  -Dsource-revision=d507673f3c3f4ca64fccfc50a9539283544c62c4 \
  -j1 --summary all
```
Require actual seven focused controls and no skip/failure; record source,
tree, blobs, pin, toolchain, exact host, command, raw output and status.
Separate later product qualification must run the unchanged upstream
module-load-prepared-cache.xsh cases and both launch/scope witnesses on
the exact admitted real native product. No new TMPDIR environment,
full graph, fake checked-import/W9 trace, benchmark, or promotion.

## Actual isolated unit result

Run 52580702456 job 162696606133 compiled the exact native unit source and passed 9/9 actual tests without any shipping product. The raw hosted job remains failed because its final predicate erroneously demanded a seven-test aggregate, omitting the two anonymous import tests. The independently authenticated [raw ZIP and selection receipt](bpoz-module-prepared-cache-native-units.json) identifies all seven unique named source controls, exact compiler filter argv, two reachable anonymous tests, prior pinned filter calibration and 27 rejecting admission controls. No rerun was necessary. Source-only unit qualification is complete; unchanged real-product module-load cases and launch/scoped witnesses still require exact product replay. W9 remains independent.

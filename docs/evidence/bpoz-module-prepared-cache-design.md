# Final600 dynamic module prepared cache: verified gap and bounded design

Exact source 6004364f498fcf6badcc3744778751944e47bbf5 (tree
bcc5016a0c6bcd3673d0d98bfb4f53ae90160354) remains frozen.
Evidence-only branch; no production code, pin, ratchet, known-gap or
expectation change. Existing two native reports both show actual disk
module count0 vs1 and missing W9 trace file. The three IDs are:

- tests/xsh/module-load-prepared-cache.xsh::test_module_load_reuses_a_cached_module_program
- tests/xsh/module-load-prepared-cache.xsh::test_module_load_build_failures_stay_catchable_with_a_warm_cache
- tests/xsh/stdlib/module.xsh::test_module_load_reuses_checked_imports

Pinned b293 exact fixture blobs db747d19aacf3b9c8a7fda589f367399436bfc33
and d373468b86eba8c44607e1a48b58625c82ab90ce. Direct local fixture-derived
scripts were run against retained actual native verification executables
Rust f9686660f7979bb1007248a260c663f24ce8d44f6965281bf6f90ced1f7737bc
(reference archive17962940897) and final600
d58e6103ee8f1a2ef32718a84041219953385e8722bd35bed16f07f2231618ac
(producer ZIP18159263094, 54,418,067 bytes SHA256
c75ba4132f4b8ea8c1e377918d77e2a5356de198a5e72ce61c6ab3d07916a419,
all CRCs exact). No new build or archive extraction. The generated loader
and five-load script are the original pinned fixture expressions with the
actual scratch paths interpolated. Direct invocation, not claim that the
three complete native harness tests now pass.

## Direct observed controls (20 rows)

| Contract | Rust b293 | final600 ZXSH |
|---|---|---|
| Off, explicit absolute cold/warm×2 | exact loaded42/84, after, status0 | same |
| Persistent cold/warm module image | cold one .module.xshprep; same path/ino/mtime/hash after each warm | zero |
| Changed bad source, uncached + both warm requests | exact catchable check error and after, status0; old module unchanged | exact same error/status/stdout/stderr; no image |
| Changed shared import 42→43 | loads43/86; old and new module images | same runtime output; no image |
| Existing ZXSH mode on + separate XSH_PREPARED_CACHE_DIR | not attempted | one stable ordinary .zxshprep across cold/warm; still zero module images |
| Five separate plugins importing shared | five exact42; real W9 checked1/hit4 | same output; no trace |

All expected outputs/status/catchability independently checked. The Rust
cold image identity (including inode and mtime) stayed unchanged through
all warm/rejected rows. Mutation of the valid import created one new
module image while retaining original. The authoritative direct receipts
are in adjacent JSON (only the private scratch-root prefix normalized;
actual source, image, and product digests retained).
Raw pre-normalization receipt SHA256 1d10a792644e242522faa1484c2ca0405edf1af8ff1a0bf4a5855d3cefa5ad00.
No timing or speed claim.

## Exact source root causes

prepared_cache.zig blob 8d27429c342dbef21dfa8667897df90ff0683fe1:93–114
admits only on/1/true with optional separate absolute XSH_PREPARED_CACHE_DIR.
The reference test sets XSH_PREPARED_CACHE to an absolute directory directly.
Correct explicit mode is independently observable, while no new default
policy is required. Existing prepared caching deliberately defaults off.

zxsh.zig 7ae0e82bdf3cf3c5340b161de9576cb6774cc8bb:137–188 enables
persistent cache only for .run; :245–250 prepareModule merely compiles
a supplied loader.Loaded with .module=arguments. eval.zig
daf6e69d75c4c4690d8ce0b11e2f9e0343914ba8:21831–21900 reads module
entry, loader.load gets transitive closure, fingerprints it, looks for
same-path/fingerprint initialized evaluator child, detects cycles, then
always calls compiler and instantiates fresh. The local initialized-child
LRU (21934–48) is not a persistent prepared-program store.

loader.zig 586cf3fa9800fa39591e379b8624d15df79820b0:193–224 fingerprint
includes canonical resolved files, bytes and import edges. Loader supplies
config files, positive import paths/canonical targets and absent resolution
probes (Loaded58–74). Existing prepared_cache.describe1171–1216 binds
manifest and absence; loadEntry1098–1119 enforces private file and directory
admission, bounded decoding; decodeAndValidate1011–1085 checks executable,
target/config/entry identity, checksum, inputs/symlinks, absent paths,
source position bounds and independent IR verifier on every load.
Persistent image store is absent, not a deliberately refused module case.

Rust b293 prepared_cache.rs d4fd3779a2c9350fa86a52e4927a1d23b2eae663:283–297
admits supplied absolute path; module_manifest136 uses its independent
module key domain and byte-script-arguments; lowered_run.rs
8ea8f7abe3d1302860c7573ec509536cf3594121:1560–1705 uses module locator,
probes and manifests, then actual checked/cold or verified image route.
Do not port Rust's entire graph/unit/proof architecture merely for two
persistent-cache contracts. ZXSH already has the narrow full verified IR
cache and can reuse it.

W9 is a separate real compiler architecture gap. Rust's cache_trace.rs
30f367f07319ce0ec1b26b21b8f60969bea58033 reports actual checked and hit
events from SharedModuleRecords (new trace file exclusive, no symlink or
truncate), used by prepare_dynamic_module (lowered_run.rs1604–1619,
1676–1682). ZXSH check.zig 580f592a825524a534a1ba186b2fe641f71113c6
1372–1472 builds a fresh checker per entire closure and graph-global
expression ID/type/ref/function tables with optional multipass list
inference. Distinct plugin roots cannot safely share those numeric
facts without a genuine reusable per-import unit representation and
remapping/provenance. A whole-root image cache does not constitute
shared checked-import reuse. Do not emit synthetic checked/hit labels,
pretend already loaded AST reuse is semantic checking reuse, or write
empty trace files. Keep the third case open independently.

## Proposed first tranche (design, root review required)

1. Honor an absolute XSH_PREPARED_CACHE value as explicit opt-in; retain
   existing on/1/true plus XSH_PREPARED_CACHE_DIR compatibility, off/default
   disabled, invalid relative/empty values refused and receipt mode
   disabled. When absolute setting is supplied it is authority for exact
   directory (not fallback user cache; don't reinterpret unrelated values).
   Existing same-UID/private-directory/file/no-follow/size/atomic writer
   admission remains mandatory. No cache enablement by default.
2. Add a narrow `prepared_cache.buildModuleKey` by reusing buildKey's
   existing configuration/executable/target/version identity and an
   explicit `cwd` variant (preserve existing top-level buildKey behavior).
   Derive a disjoint module-domain part binding actual normalized entry
   operand/canonical path/entry text, effective module-search value and
   logical cwd, full loader.fingerprint (including transitive edges),
   explicit .module purpose and script-arguments domain text/bytes. Use
   suffix .module.xshprep as separately derived key, never copy/rename a
   run image or accept it for module purpose. Keep existing format and
   validation; separate domain binds header config digest. Do not cache
   if entry's actual host path differs from normalized loader authority
   (incl. lexical .. across symlinks). Verify canonical key aligns with
   fresh loaded.files[0] and positively resolved entry.
3. Let normal application runScript install optional persistent module
   cache admission on Host (default false for injected/test compiler
   callbacks; no new caching behavior under native test preparation,
   coverage, foreign/synthetic host). In loadChild after actual
   loader.load/fingerprint, current initialized-child and active-cycle
   checks remain before prepared-image lookup. Restrict new disk-cache
   access to ordinary executing machine without parallel worker/stage
   contexts; current cached_exe_digest is non-atomic and first access
   must not race in workers. Use original explicitly admitted cache policy
   and effective module resolver environment/cwd. No new global cache
   owner or parallel optimization in this tranche.
4. Load via **existing fully validated load**, not loadUnchecked;
   additionally compare cached source map (all bytes, file ranges/path/
   first-line and line starts) to freshly loaded.source and exact
   described fresh manifest+absence sets to ensure cache binds this
   loader graph and resolution, not a valid unrelated image. Verify
   script-argument domain of cached program/global0 using verified
   types, module domain header and unchanged normal module contract path.
   A mismatch, malformed or refused image falls back to the ordinary
   compiler. Use freshly loaded source authority with verified cached
   immutable IR only. Keep all allocations in ModuleImage's existing
   per-image arena; never serialize initialized module globals/closures/
   heap/host resources. Instantiation after cache hit is the same
   canonical path as cold including module initialization and failure.
5. On compile success only, construct normal describe(loaded...), verifying
   actual path/config/import/absence authority; existing bounded atomic
   writer creates .module.xshprep. Failed checking, unsupported source
   or refused publication must not write a module image or rewrite an
   existing valid key. Image hit does not rewrite inode/mtime; newly
   valid changed transitive input gets a separate content/closure key;
   previous initialized-child LRU invalidation remains untouched.
   Explicit cache unavailable/unwritable or mismatch does not turn a
   recoverable language result into host failure. On cache off, preserve
   exact prior route. This intentionally still reads/parses the loaded
   closure before lookup (current fingerprint authority); saves checking
   and lowering on genuine qualified warm hits, with verifier preserved.
6. Evidence: native focused tests for mode default/off/absolute/on+dir/
   relative/receipt, exact module key separation for argument domain
   and run vs module, same raw verifier/tamper/wrong key/shadow/symlink/
   changed input/absent path checks. Drive the unchanged pinned two
   module-cache tests plus direct traced cache-hit/miss counters at real
   load branch (not W9), expected inode/mtime/hash stable on repeated
   hits, direct rejected/failure catchability byte-exact, changed
   imports & search root/cwd, restored original source, same-text
   distinct nominal identities, corruption/dropped/truncated image
   fallback, private permission/no-follow restrictions. Prove warm
   cache actually bypasses compiler with a narrow source-bound unit
   counter/hook and independently validated IR, not inferred from file
   presence. Preserve both current ordinary script cache tests and
   dynamic-module native semantics; no full graph now.
7. W9 per-import checked reuse remains separate future architecture
   ticket. Even if both disk contracts qualify, the third known gap
   stays open and no fake trace is emitted. Need real shareable checked
   import records keyed by canonical dependency closure, role,
   argument domain and context with safe remapping or unit interfaces;
   evaluate against changed-import/invalidation and private nominal
   identity witnesses before considering instrumentation/control.

This tranche implements a real persistent verified module-image cache
through existing machinery, not a new cache service, unit graph, or
trace imitation. No release/promotion action and no performance claim.

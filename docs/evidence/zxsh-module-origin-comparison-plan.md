# Comparison-only nominal module origin admission (BPOZ-339)

Disposition: design only, no source edits, qualification or new API admission.
Base: 26ffb0e39f0cefc906f12740a7df70a181f977a9/tree
9a453ae54bf57cbbd0ce5da556121af332dfba96 (loader foundation, peer-approved only).
Pinned source blobs under apps/zxsh/src:

| File | exact blob |
|---|---|
| loader.zig | 299dbf2d80ea3cc0331666f4cf1bf3ffa91ac92e |
| ir.zig | c061c60edb077faf45e020606529cc0bc44d24da |
| lower.zig | cacac54a378d85052568cbdfafe42c4004f08f9b |
| verify.zig | 028cfcd57928a056386b476abbe345f59e846955 |
| prepared_cache.zig | d6d9c34b8dda9121af36eb970c594fb44311668a |
| zxsh.zig | 8a5d19045f604e5cd39692c8aae25a8972f1b528 |
| command_program.zig | be4f800c30bff8d025eeff58b5220e097b35b1b8 |
| check.zig | 4c9e3b5374e04f790bb7bd6c1e8bb8ff156dd8c4 |
| types.zig | 5bf3ed36de95a62b7edb40b42f40af37c2ac315e |
| eval.zig | 9da4f3a99f42c75f9014ebc2767f15686d72d25a |

## Acceptance and non-goals

The exact original Rust witness is
tests/xsh/module-load-prepared-cache.xsh::test_a_contract_family_does_not_meet_a_loaded_module_family_of_the_same_name
(blob db747d19aacf3b9c8a7fda589f367399436bfc33 at reference b29303014216eda9e3ec3625f37d1b89d9003c34).
It creates two distinct authored declarations `error E = A`, one in the
loader and one exported by loaded fam.xsh, and requires a contract with one
required zero-argument pure method `f() -> Result[Int, E]`. It never invokes
the method. In all three original cache settings (off, cold, warm) status
must be 0, output contain:
```
module does not satisfy its contract: mismatched export `f`: expected `export pure f() -> Result[Int, E]`, found `export pure f() -> Result[Int, fam.E]` (the return type is Result[Int, fam.E], the contract declares Result[Int, E])
```
and never contain "required". This should be an ordinary schema failure
returned by require, not a checker refusal, process failure or generic
unsupported result. Exact source and Rust native controls are in evidence
540b8fc689148a40452a83ee0980db0c7995f5b5, Rust oracle hash0e616679...,
privacy oracle89c4068e.... Existing direct Rust same-spelling different
canonical path/same bytes control also expects an exact mismatch with both
diagnostic names printed `common.E`. Display strings are not identity.

No typed error or Result transport, same-origin success or module callable
execution is introduced. Same-origin/different index, symlink alias and
private qualified annotation are known Rust positives and explicit candidate
holds. Do not label a known equal/unknown origin as schema mismatch. Private
unqualified type, qualified constructor/variant visibility, cycle and missing
import behavior remain unchanged. Do not modify moduleData, moduleCallType,
moduleTypeFits, moduleParameterFits, copyModuleData, copyModuleError, typed
Error ownership, descriptor authority, or existing enum transport rules.
No cross-module family name/ID relabeling. No new filesystem read or
permission in loader, and no cache hit claimed as security authenticity of
arbitrary checked IR source semantics; the cache verifier proves structural
IR validity, not semantic equivalence to arbitrary source.

## Proposal: narrowly relevant stored map plus independent admission

Introduce an immutable Program module-origin table using the loader's existing
OriginKind and spelling from Loaded.files / check.Module.file, in the exact
module-index order (entry index zero; imported modules and builtins in their
discovered positions, not initialization order). Record kind + canonical/path
observation, not a new path read. A first-acquisition tag is not per-alias
edge, inode authority, or current file existence. Keep untrusted kinds
represented, but do not use lexical fallback, synthetic, builtin or descriptor
as cross-program matching authority in this initial ordinary path-only slice.
Use only demonstrated realpath_observed file identities with absolute,
normalized, non-NUL paths and unambiguous basename presentation.

Bound map relevance independently of the cached array: require it if the
verified program has a deliberately narrow signature-only module contract or
a dynamic callable export of that exact return signature. For initial scope
type is direct Result[Int, named user ErrorFamily] (family.module != null);
single required pure zero-parameter method, no values, optional, let-type,
schema/default clauses, mixed contract or wider typed-result domain. This is
not a general typed_result admission. For an exported witness only the
function's existing ret, params/kind and export metadata matter. All unrelated
programs have an empty table. This keeps ordinary non-origin-bearing prepared
cache behavior unchanged. In lowering derive the table from the actual module
array once (no per-Type duplicated paths), including all module indices if
relevant; retain the original existing local nominal type IDs. The defining
index is from checker errorFamily at check.zig:5875
(`self.module`), not the importer or selected alias index; prove imported
alias/reexport shares the exact original type table entry, and derive each
row from the original check.Module.file mapping populated by
prepareLoadedWithCoverage, not the separate initialization order. For
fileClosure the synthetic index zero and remapped copied files have their
actual new indices; nothing transfers old local IDs across that transform.

Verifier checks shape before indexing: independently derive relevance from
already validated contract/export metadata; exact-required means no missing
table, unexpected table rejected if no relevant signatures; check bounded
array and row strings/tags, no duplicate canonical origins (loader dedup),
relative paths/NUL/inconsistent kind, all relevant family.module indices
in range and realpath_observed; validate other nominal module references when
map present against their actual typed domains, respecting existing built-in
enum sentinel maxInt(u32) and built-in ErrorFamily.module null. Do not invent
a family module index for builtins or graph-less hand-built IR. Structure
verification can prove bounds and shape only. Verify exact row count, order,
kind and spelling against actual Loaded.files at fresh-source admission and
at dynamic prepared-cache read. zip row identity by index; never compare by
unordered path set, display name, source digest or a path membership test.
Require Loaded.source and source.files correspondence and existing
sameSource/sameManifest (positive and negative resolution inputs). An
otherwise well-structured table with swapped equal-byte origin files still
fails this exact fresh graph comparison.

## Cache routes

* prepared_cache wire is positional generic Writer/Reader, so bump
  format_version 10 -> 11 and retain target/executable/config/text keys,
  existing byte/recursion budgets, private directory and file checks,
  raw checksum, inputUnchanged same-descriptor canonical/bytes verification
  and independently verified IR. No old cache compatibility claim.
* Ordinary prepared_cache.load and loadUnchecked have no fresh graph: reject
  every origin-required program, every unexpected map, and every omitted map
  when signature shape requires it. Refuse before returning executable or
  interface; fall back through existing normal prepareCached loader route.
  Do not call loader twice on ordinary origin-bearing cold prep. Skip
  describe/write/storeParts for these ordinary programs: there is no useful
  admitted ordinary cache hit in this tranche. No newly introduced loader
  graph reads for ordinary non-relevant cache.
* Dynamic prepareModuleCached has fresh Loaded, loader.fingerprint and
  actual entry canonical already. Pass expected Loaded into the private
  cache decode/admission route, compare full origin table against that
  independent graph before return, then existing loadModule
  sameSource/sameManifest/moduleArgumentsMatch. A cached program passed to
  describe cannot provide the expected map itself. Reject if absent, changed,
  duplicate or otherwise forged even with recomputed checksum. On miss
  existing compiler path and store only actual graph-produced verified map.
* Main entry Source.path and all Source.files.path are diagnostic display;
  splitText maps by source-content digest, not module identity. Manifest
  membership and matching digest cannot distinguish two equal-content files.
  Interface cache uses Source.init(..., "") while retaining inherited types
  and contracts; command_program.command copies Program while interface
  manually reconstructs it. Either refuse building/storing origin-required
  parts or preserve map for nonexecuting interface with unchecked admission
  refusing. Prefer refuse/suppress both at store/read, no invisible
  selector bypass. Recheck actual executable admission independent of any
  unchecked selection route. Explicit tests for whole/command/interface.
* Checked-leaf cache has imported constants, not Program/type graph; do not
  alter its wire; assert no nominal authority reused from scalar leaves.

## Contract-only comparison, with independent barriers

Add a narrowly named predicate separate from moduleCallType: the single
comparison-only contract shape above, never a general transport category.
Check runtimeModuleContract may accept only this shape with qualifying actual
loader provenance. The checked method remains uncallable. Checker's
dynamicCall must explicitly reject method return when moduleCallType == null;
dynamicModuleProjection (typed get?) must reject it before publishing
moduleCallable or capture facts. The verifier's structure currently rejects
all methods with unsupported moduleCallType, so add only the explicit
comparison-only shape and validated table above. Reject a .module_callable
descriptor that references a nontransportable method, and independently
reject .module_callable instruction and .module_call return before runtime
dispatch. Optional direct call, projected get?/call, direct expression
receiver and function invocation all funnel through these guards. Guard any
checked erased .module_get/unknown projection on signature-only handle against
publication, including utils.cache foreign callable path; the raw Loaded
get path is not widened. No matching handle is ever returned for this
comparison-only contract: a single final runtime checkChildContract barrier
before the success/null return must reject comparison-only admission even
if some existing missing/optional, generic, schema or other compatible route
would have returned success. It must finish with conclusive mismatch
schema failure, or unsupported (equal/unknown), never successful validation
or .ok(module_handle), including malformed/forged descriptors. Keep this
central no-success barrier in addition to every independent call/projector
guard.
This ensures a forged call cannot exploit the relaxed structure rule and
ordinary non-signature exports remain unchanged.

In eval.checkChildContract compare only exact qualifying typed nominal
signatures (Int success, pure, zero args) using actual independently admitted
origin rows selected by family.module on caller and child. Distinct canonical
origin is the proof of incompatible declarations, even for same name/bytes/
layout/local index. Do not take equal canonical path as a transport proof;
return explicit unsupported before producing a handle. Missing, ambiguous
or untrusted origins are unsupported, never an invented schema mismatch.
Other contract structures or different child signature not in this calibrated
scope remain on existing conservative paths; no broadened success. Exact
diagnostics for the local E vs child fam.E and imported common.E vs common.E:
qualify child's family for display, parent module index0 unqualified;
imported types may use canonical file basename stem only as presentation
where actual Rust controls establish it. Preserve known diagnostic scope,
do not alter global types.format or use basename as semantic equality.
If alias-specific or complex qualification needs more than this, hold it.

## Required controls before linked approval

1. Existing loader two new tests and root descriptor assertion; exact graph
   index remap/closure/reparse, dedup/cycle/missing/import privacy.
2. Fresh map: two same-content files in distinct dirs, lexical fallback vs
   realpath, unique order differs from initialization order, same path via
   symlink alias dedup, builtins and synthetic placeholder, descriptor
   tag not ordinary origin authority. Exact no extra path reads.
3. Verifier malformed: absent required, empty required, unexpected irrelevant,
   out-of-range family index, invalid kind/relative/NUL/duplicate rows,
   missing and extra rows, wrong canonical path and swap two same-byte
   files. Structural-only vs graph-auth tests distinct: coherent swap may
   pass structural shape but must fail actual Loaded map admission.
4. Cache real compiler/wire: valid new dynamic image, actual hit without
   compiler, old version refusal, missing/duplicate/reordered/forged maps
   with recomputed payload digest rather than byte corruption alone; same
   file bytes/different canonical path, changed symlink canonical target,
   same alias canonical row (existing manifest still invalidates redirects),
   wrong kind, stale/negative input. Existing static root key/source checks.
   Assert ordinary relevant cache off/cold/no-hit, including interface part
   and selected command, correct cold result each time, no typed map authority
   from cache; existing non-relevant cache off/miss/hit and CLI part route
   preserved. Corruption and allocation-failure controls remain.
5. Checker + verifier arranged call/projection negatives: direct
   .f(), projected get?("f"), projected .call, direct anonymous receiver
   .f(), callable invocation, checked erased .get, utils.cache projection,
   optional path and malformed manual descriptor/instruction. No new
   contract method result transport, no handle published.
6. Exact frozen native original mismatch ID: unchanged off/cold/warm script;
   expected substring, successful process, no "required"; the original
   asserts those outcomes under three configured cache settings, but does
   not assert an actual cache hit. Report ordinary origin-bearing cold
   preparation separately from the dynamic module warm cache hit proved
   against fresh Loaded graph; do not call ordinary re-prep a warm hit.
   Independent
   direct exact Rust/candidate stdout+stderr comparison for original and
   same basename/different canonical path same bytes. Retain same-origin and
   symlink alias success/call as explicit candidate unsupported holds (not
   mismatch), and existing private-family transport original and stream
   delegation original held. Existing previously green module/app/test
   groups retained; no automatic promotion.

This next tranche crosses lower/verify/prepared_cache/command_program plus
checker and evaluator; some active peer source touches these files. Root
and peer to decide whether to stage map/cache-only groundwork first, or a
single coherent comparison tranche. Do not merge partial metadata with any
runtime consumer until all independent admission barriers verified. Current
source foundation has no linked proof; map/cache and comparison should
eventually share one frozen product and focused controls, not trigger
independent broad builds or duplicate qualification.

Independent integration peer reviewed initial plan 01821aa6 and approved
its scope with the two explicit defining-index and central no-success
barriers now incorporated. This remains a design only.

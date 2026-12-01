Prefix: BPOZ
Next: 156

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.

### BPOZ-144 · P1 · Z2: block statements and record field shorthand

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/parser.zig:1484 and the statement parser; check.zig, lower.zig scopes; Rust src/syntax/parser
- **Problem:** zxsh parses `{` at statement position as a record literal and refuses `{ let ... }` scope blocks and `{root, source}` shorthand fields as `this record or map literal`. The label is in 219 native test files, 34 of them in the Z2 closing set, and is the only gap in eight closing-set files (parametric-records, yield-delegation, stdlib/stage-result-contracts, stdlib/cli_constants, stdlib/cli_commands_constants, stdlib/text, stdlib/fold-callbacks, full-inference-effect-union).
- **Recommendation:** Match Rust XSH's statement-position `{` disambiguation and block scoping (bindings end at `}`, shadowing, last-expression value if Rust gives one), and shorthand `{name}` record fields. Consumer: tests/xsh/parametric-records.xsh (fewest gaps, most tests, by the closing-set rule); it closes when every test in that file matches. Labels that other tickets own and that this change unmasks are recorded and left to their owners.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-148 · P1 · Z2: assignment to record fields and list indexes

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/parser.zig:314 (`assignment to this target`), check.zig, lower.zig
- **Problem:** zxsh refuses `pair.right = 2` (and other non-name assignment targets) as `assignment to this target`. The label is in 75 native test files, 10 in the Z2 closing set, and is the only gap in tests/xsh/proof-provenance.xsh (13 tests).
- **Recommendation:** Consumer: tests/xsh/proof-provenance.xsh (fewest gaps, most tests after BPOZ-147, which waits on a design); it closes when every test there matches. Match Rust's rules for which targets are assignable (field of a `var` record, nested fields, list index, compound operators on them), value semantics of the update (does it copy-on-write a shared record or list?), and its diagnostics for assignment through a `let` binding, an unknown field or a type mismatch. A new typed IR op with its own verifier rule is allowed.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-150 · P1 · Z2: test helper argument forms

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig and eval.zig, the `test` module helpers; Rust's test module (src/modules or src/runtime test helpers) and docs/TESTING.md
- **Problem:** zxsh refuses several argument forms of the `test` module helpers. Frontier files (closing-set files in parentheses): `test.temp_dir` with named arguments 63 (21), `test.run_script` with these arguments 28 (6), `test.expect` with `env:` 19 (8), `test.temp_path` with named arguments 17 (1), `test.run_xsh` with these arguments 15 (10), `test.temp_file` with named arguments 15, `test.expect` with `stdin:` 4 (1). They also sit behind other gaps already fixed in parametric-records, proof-provenance and the stdlib cli tests.
- **Recommendation:** Consumer: tests/xsh/yield-delegation.xsh (one gap, `test.temp_path` with named arguments, 11 tests, by the closing-set rule); it closes when every test there matches. Port each helper's named and optional arguments as Rust defines them (names, defaults, validation errors, temp naming), with paired native cases for each form and its misuse.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-11 · P2 · Native crypto technical qualification complete; owner production sign-off pending

- **Area:** XSH campaign M3
- **Where:** build.zig:5,18; libs/tls/build.zig:48-54,85-121; libs/tls/PRODUCTION_READINESS.md; libs/tls/src/crypto; docs/architecture.md; laputa-systems/graviola@6c51949
- **Problem:** The technical evidence for BPOZ-11 is now recorded on main: 4742 Wycheproof pass / 0 fail / 294 skip, 3611 graviola differential agreements, a Welch timing screen with 0 leaks, Ed25519 CertificateVerify, ReleaseFast benchmarks, and a native-root default that refuses libcrypto in release profiles. The roadmap decision requires the pure-Zig native backend for production, but the owner has not granted production approval. Formal dudect is unavailable on this host; no third-party audit or Linux native host run was performed.
- **Recommendation:** Owner reviews libs/tls/QUALIFICATION_EVIDENCE.md and the merged qualification lanes, then either grants production sign-off explicitly or records the remaining concerns. This ticket stays open until that decision; do not close on implementation presence or recorded counts alone.
- **Fix with:** architect
- **Effort:** L

### BPOZ-21 · P2 · HTTP/3 frame mutation failure is reported as a successful build

- **Area:** HTTP fuzzing
- **Where:** libs/http/src/h3/frame.zig:431; libs/http/build.zig:403; docs/commands.md
- **Problem:** On macOS arm64 with Zig 0.17.1, ./zig build fuzz -Dmodule=http -Doptimize=ReleaseSafe --fuzz=10K --summary all reported expected 54, found 42 in h3.frame.test.fuzz parse against a bounded model, saved a crash input, then exited zero and reported 600/600 corpus tests passed. The test used seed 0x1d4ef92a. The model mismatch and its production significance still need diagnosis.
- **Recommendation:** Isolate the frame-model disagreement and retain a deterministic regression. Make the mutation lane report a nonzero outcome when a target fails, and verify that corpus replay continues to report its own result.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-22 · P2 · Fastmem libc resolution test fails on Linux aarch64 with musl

- **Area:** Native verification
- **Where:** libs/fastmem/src/bench_fastmem.zig:193; docs/architecture.md
- **Problem:** In an Alpine 3.23.8 aarch64 VM on an arm64 host, ./zig build test-unit -Dmodule=fastmem --summary all failed bench_fastmem.test.resolution rejects executable glibc and libc builtins. The affected artifact passed eight tests and skipped one. The same compiler bundle ran the uring unit lane successfully.
- **Recommendation:** Reproduce on Linux aarch64 with the bundled Zig. Identify whether the resolver or its fixture depends on glibc, correct the contract and retain coverage for both musl and glibc.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-24 · P2 · QUIC loss-recovery test failed during the fresh offline aggregate

- **Area:** QUIC verification
- **Where:** libs/quic/examples/hq.zig:626-658; libs/quic/src/io/Core.zig:1323-1344; scripts/offline-check.sh
- **Problem:** A macOS arm64 offline aggregate using Zig 0.17.1 failed the hq loopback case that drops two datagrams out of every five in each direction, with build seed 0xd7be2da6. The failure was in exchangeThrough reading the response. Running the QUIC package alone with the same sandbox and caches passed all 18 hq tests. Timing or another shared input is suspected, but the cause is unproven. A second occurrence at dd0af823 (seed 0x6103e5ec): the offline aggregate failed libs/quic/src/io/Core.zig:1344, 'RFC 9002 §6.1.2, a loss timer's STREAM data leaves in the same turn', expected .loss, found .none, consistent with the time threshold already elapsing before the acknowledgement under load. The package alone passed 8 of 8 runs.
- **Recommendation:** Reproduce the failure with the aggregate under a controlled load, retain the failing relay trace, and repair the test or protocol behavior without removing the packet-loss scenario.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-103 · P2 · Process capture overflow is only visible after collection ends

- **Area:** XSH campaign Z3
- **Where:** libs/process/src/root.zig; libs/process/README.md (Differences from XSH)
- **Problem:** BPOZ keeps draining and discarding output past the capture limit and reports truncation when collection finishes. XSH kills the process group and fails with capture-limit, so a zxsh wrapper that checks the final flag never returns for a child that writes forever. Timeout kill policy and the ENOEXEC fallback through /bin/sh are also absent.
- **Recommendation:** Add an overflow notification or equivalent bounded mechanism that lets the caller apply XSH's group-kill policy promptly, adapt timeout escalation, and decide ENOEXEC fallback, each with an XSH-witnessed test including an unbounded writer.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-104 · P2 · SQLite wrapper does not implement XSH's sqlite module contract

- **Area:** XSH campaign Z4
- **Where:** libs/sqlite/src/root.zig; libs/sqlite/README.md; ~/repos/laputa-systems/xsh docs/SPEC.md#sqlite at 95e01dd7; vendor/sqlite3
- **Problem:** XSH 95e01dd7 defaults to a 5 s busy timeout and enables foreign keys; execute rejects result-producing statements before stepping; whitespace and comments may follow the one statement; results are owned and capped at 1,000,000 cells; a caught statement error does not roll back the transaction; aliases share close state; scope cleanup never commits. libs/sqlite defaults to a 0 ms busy timeout, returns borrowed rows, treats any tail as MultipleStatements, and its engine compile options have not been compared with XSH's bundled SQLite.
- **Recommendation:** Implement the module in a zxsh adapter over libs/sqlite, changing the wrapper only where a mechanism is missing (for example tail classification), and port XSH's sqlite tests through the paired runner. Compare compile options and record every difference.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-105 · P2 · Verified extraction lacks XSH's formats, codecs, ownership and special files

- **Area:** XSH campaign Z4
- **Where:** libs/extract/README.md (Differences from XSH); libs/extract/src
- **Problem:** The verified entry point accepts TAR with plain or gzip input only. ZIP, the other outer codecs, ownership = .apply and special = .create are refused, all of which XSH supports.
- **Recommendation:** Close each difference with the XSH archive corpus at the zxsh target as the witness, keeping validation before publication.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-107 · P2 · Z2: zxsh has no collection values

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src; XSH docs/SPEC.md 4.5, 6.4, 6.6, 7
- **Problem:** List, Map, Record and Set literals, indexing, slicing, destructuring and element assignment are unsupported; collection and path expressions are the first unsupported construct in 137 of the 493 unchanged XSH files the Z1 sweep refused.
- **Recommendation:** Add collection values with XSH value semantics (an update copies; earlier aliases keep their contents) through check, indexed IR, verification and execution. Accept when no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table, and the value-semantics witness in docs/roadmap.md passes through ./zig build zxsh-parity.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-108 · P2 · Z2: zxsh has no methods, field access or postfix operators

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/parser.zig parsePostfix; XSH xsht api summary (204 methods on 22 receivers)
- **Problem:** Method calls, field access, indexing suffixes and postfix ? are unsupported; a suffix is the first unsupported construct in 53 refused unchanged XSH files.
- **Recommendation:** Implement receiver methods and module functions from the registry inventory (apps/zxsh/compat/inventory/api.tsv) in slices, starting with Str, Int and List, each with its checked signature. Accept when no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-109 · P2 · Z2: zxsh cannot declare types, records or enums

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig; XSH docs/SPEC.md 4.7, 4.8, 4.12, 4.13
- **Problem:** type, record schema, enum, optional and union types are unsupported; a type declaration is the first unsupported construct in 65 refused files and enums in 15 more.
- **Recommendation:** Add declared types, constructors and optional types with XSH's assignability and narrowing rules. Accept when no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table, with the unchanged positive and rejected snippets that exercise them passing through the paired runner.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-110 · P2 · Z2: zxsh has no Result values, error declarations or matching

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src; XSH docs/SPEC.md 4.10, 6.8, 6.10, 8.3-8.5, 8.8
- **Problem:** Result, ?, ??, error declarations, match and patterns, try and fail are unsupported; error declarations alone are first in 26 refused files.
- **Recommendation:** Implement errors with XSH's propagation boundaries, error identity and precedence. Accept when no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table, and the cleanup-order and error-precedence witnesses pass.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-111 · P2 · Z2: zxsh lacks effect lists, inference and full parameter forms

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig; XSH docs/SPEC.md 5, 9.2, 9.6
- **Problem:** Effect lists are unsupported (first in 46 refused files), as are untyped parameters with inferred types, defaults, named arguments and rest parameters.
- **Recommendation:** Add effect lists and effect checking, local and parameter inference, and the parameter forms. Accept when no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table, with the unchanged effect and inference snippets passing through the paired runner.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-112 · P2 · Z2: zxsh cannot load modules

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src; XSH docs/SPEC.md 3.3, 4.9; src/loader.rs, src/project.rs
- **Problem:** Implemented: use/export, resolution beside the importer, through XSH_MODULE_PATH and the entry's project roots, doc-comment and top-level rules, cycle rejection, one program checked before effects, module initialization order, multi-file diagnostics and call paths. Remaining: `export use`, module-qualified types and error families (`alias.Type`, alias identity of types and errors), `module.load`, and the native tests' support modules, which need features beyond modules. The pinned tests/xsh/checker-modules.xsh also requires check.hyphenated-module-alias for an implicit binding such as use PKGBUILD-x86_64. zxsh currently accepts it when the module exists. The explicit as PKGBUILD_x86_64 form must continue to work.
- **Recommendation:** Implement module resolution beside the importing file, XSH_MODULE_PATH and project roots, checked as one program before effects. Accept with the module fixtures and the alias-identity witness.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-113 · P2 · Z2: zxsh has no managed resources or cleanup

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src; XSH docs/SPEC.md 4.11, 8.7, 10.4, 11.8; crates/xsh-registry/src/managed_resource.rs
- **Problem:** defer, errdefer, with scopes and live resource handles are unsupported, and nothing tracks close state across aliases.
- **Recommendation:** Model managed resources so aliases share identity and close or cursor state, and cleanup runs in XSH's order on every exit. Accept with the ownership tests and the cleanup-order witness through the paired runner.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-119 · P2 · zxsh does not relay SIGTERM to a running command or clean up on cancellation

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/eval.zig runCommand; XSH docs/SPEC.md 12.1-12.3
- **Problem:** runCommand waits on its child with no signal owner. SIGTERM delivered to the zxsh process alone ends it while the `run` child, in the same process group, keeps running; XSH's cancellation and exit-status rules are not implemented. Found by the standards review of 6a3f294f.
- **Recommendation:** Probe the oracle's behavior for SIGTERM and SIGINT during `run` (delivery to the process versus its group, the child's fate, the exit status), then give the evaluator one signal owner that cancels and reaps the child and exits as XSH does, with paired-runner witnesses.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-125 · P2 · zxsh has no streams

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src (parser refuses `stream` and `yield` as statement heads); XSH docs/SPEC.md streams; tests/xsh/ergonomics-extended.xsh:70
- **Problem:** `stream NAME() -> Stream[T] { yield ... }` definitions, `yield`, and stream delegation `yield @child()` are refused with the frontier labels `stream` and `yield`. Five Z2 closing-set files carry them at 29c8d423. Consuming a stream (`|> collect`) also needs BPOZ-107's pipelines.
- **Recommendation:** Add stream definitions, `yield`, `yield @stream` delegation and the stream consumption the closing-set files use, with XSH's laziness, ordering and diagnostics; probe each against Rust XSH first. Accept when no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table, with authored paired cases for definition, yield, delegation and early exit matching through the paired runner.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-135 · P2 · Z2: parameter inference increments after BPOZ-132

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/infer.zig, check.zig, lower.zig; Rust src/sema/constraints/*, guarded_requirements.rs, callable_application.rs, recursive_components.rs
- **Problem:** BPOZ-132 lands type variables and requirement-free schemes for pure functions. The rest of Rust XSH's parameter inference, from the 2026-11-29 expert design, blocks the remaining inference files in the Z2 closing set.
- **Recommendation:** Work these as slices in order; each lands with all checks green and drops named refusals as it goes. (2) Order independence: check a function on demand at its first forward reference, in its declaration's scope, and refuse a body that reads a global not yet checked (full-inference-order, operation-boundaries). (3) Procs with the Result[T, Error] envelope and a finite effect contract, and defaulted parameters without a type, check.infer-param (full-inference-deferred-effects, generic-proc-bare-returns). (4) The requirement framework, solved after the body: equality, Display conversion, arithmetic, ordering, negation and store-value first, with codes as Rust check/args.rs:349-388 and operator choice in the instance overlay (full-inference-uint-arithmetic, full-inference-result-storage, full-inference-equality). (5) Row variables and field requirements (full-inference-equality, inferred-compound-list-append, full-inference-row-flow). (6) Known-arguments, non-null guards (guarded_requirements.rs:84,349), the ?? fallback, optional chaining and nullable storage bounds (full-inference-order, deferred-fallback, projected-fallback, guarded-row-null-input). (7) Method families and single-receiver anchoring (generic-path-transforms, operation-boundaries test 1). (8) Recursive components (decl.rs:1225-1279), callbacks, generic functions as values, and iteration (null-arguments, operation-boundaries tests 3 and 4, generic-pipeline-*). The order follows from the frontier rows for these files. Re-pick each slice's consumer by the closing-set rule when it starts.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-137 · P2 · Z2: Str.replace and the tests of full-inference-recursive-components.xsh

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig, lower.zig, eval; tests/xsh/full-inference-recursive-components.xsh at the target
- **Problem:** The closing-set rule picks tests/xsh/full-inference-recursive-components.xsh (1 gap, 21 ids). Its only check gap is `this method`: `Str.replace(old, with: new)` building nested sources for test.run_xsh. Once it checks, its test bodies run nested scripts that exercise recursive inferred components, whose labels are not yet known.
- **Recommendation:** Implement Str.replace with the `with:` named argument as Rust XSH does at the target (probe empty patterns, no match, overlapping and repeated matches first). Then run the file under the frontier and work its unmasked `test:` labels. A label owned by a BPOZ-135 increment other than (8) is out of this slice: stop and report the labels with their frontier rows. Accept when every test id in the file matches its recorded outcome, or at the reported stop. Status 2026-11-29: Str.replace landed (da2f242d). Its test bodies then exposed labels of BPOZ-135 increments 2, 3, 4, 6 and 7 (forward calls, untyped proc parameters, == and - on inferred types, if-let guards, byte_len on an inferred type); resume this slice after those increments land.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-147 · P2 · Z2: module types and module.load(...).require

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/parser.zig:656 (`a module type`), check.zig, the module loader; Rust src/sema (module types), the `module` stdlib
- **Problem:** zxsh refuses `type Api = module { ... }` (parser.zig:656, `a module type`; `exact module` is mislabeled `validated types`) and has no `module.load`. The label is in 23 native test files, 3 in the Z2 closing set. tests/xsh/callable-aliases.xsh cannot close under this ticket: behind its module type sit BPOZ-107/108 labels (`test.expect` env:/stdin:, `range`, `test.temp_dir` named arguments, run_xsh/run_script forms, empty lists, methods) and callable values (`a function used as a value`, `calling a local value`, `export let format = implementation.render`).
- **Recommendation:** Design (2026-11-29 expert lane), option A: each `module.load` compiles and verifies the module as its own child Program (compiler callback on Host, child Machine sharing the heap, module state in the child globals, cached by path and bytes like Rust lowered_run.rs:7658). New typed ops only: `module_require` (fused `module.load(p)?.require(C)?`, Rust module_contract.rs:63-308 messages and facets, defaults never compared) and `module_call` (export index plus arguments, `none` for omitted ones filled by the callee`s defaults as Rust indexed_run/calls.rs:122-150), each with its own verifier rule typing the call by the contract. Slices: S0 checker only: parse `module {}` and `exact module {}`, static satisfaction `let r: C = static_module` with Rust`s type-mismatch and `missing export` notes, calls lowered to the existing `call`; consumer dev/tests/test-stage-runner.xsh. S1 `module_require` and `module_call`; consumer private-pure-inference.xsh::test_private_pure_inference_module_private_capture after BPOZ-108 lands `test.temp_dir` with `name:`, plus authored witnesses for missing, mismatch, exact, load failure and callee defaults; unfused load, `.get`, optional entries and Result/enum/callable exports stay refused. S2 callable values (a callable Slot kind and `call_value`): changes the value representation, so an owner decision, taken when a closing-set file needs it. Rust defects found: wrong span for errors inside a loaded module, an internal compact.indexed-build diagnostic for `let f = m.identity`, and `.require` accepting a contract default the export lacks; laputa-systems/xsh#21, #22 and #23. zxsh matches the pinned behavior until the pin moves.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-151 · P2 · Z2: iterate a lazy integer range

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig and lower.zig, for loops; XSH src/sema/check/call.rs and src/runtime/value.rs
- **Problem:** The unchanged tests/xsh/default-parameters.xsh is refused on its direct range call, hiding the outcomes of 24 tests.
- **Recommendation:** Support direct for iteration of the builtin range with the pinned Rust bounds, direction, and evaluation order, then run default-parameters.xsh unchanged. Record any unmasked labels under their existing owners. Standalone streams are tracked by BPOZ-125.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-152 · P2 · Z2: collect yielded values into a list

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/ast.zig, parser.zig, check.zig, lower.zig; XSH docs/SPEC.md 6.9 and src/sema/check/collect.rs
- **Problem:** The unchanged tests/xsh/full-inference-metamorphic.xsh is refused at collect blocks, hiding the outcomes of eight tests.
- **Recommendation:** Keep testing the unchanged consumer as its eight remaining labels are implemented by their Z2 owners. Direct collect blocks landed. Remaining collect inference cases include contextual list types through value branches and a leading untyped empty list splice.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-153 · P2 · Z2: destructure record items in for loops

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/ast.zig, parser.zig, check.zig, lower.zig; XSH docs/SPEC.md loop bindings
- **Problem:** Seven of eight unchanged tests/xsh/record-update.xsh cases match. The remaining case propagates a typed error in the middle of a dotted update, runs a deferred block, matches the error payload and checks that the published record kept its previous value.
- **Recommendation:** Keep the unchanged consumer open for typed Result matching (BPOZ-110) and lexical defer (BPOZ-113). Paired cases cover ordered spreads, typed replacements, quoted field names, erased Record access and rejected Map update shapes.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-154 · P2 · Z2: infer empty lists from sibling collection items

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig; tests/xsh/signature-cli-metadata.xsh at XSH 3b22d0a44
- **Problem:** The unchanged CLI metadata tests refuse an empty arguments list inside a record even though sibling records supply its element type.
- **Recommendation:** The paired empty-list-siblings, empty-list-sibling-mismatch, empty-list-sibling-method and empty-list-sibling-loop-method cases match pinned XSH. The unchanged tests/xsh/signature-cli-metadata.xsh checks and its invalid Path default test matches. Keep the slice open until BPOZ-124 lands CLI signature metadata and subcommand routing for the other seven tests. Rust XSH rejects some inferred receivers of len() with compact.indexed-build at the pin and at upstream 721729986 (laputa-systems/xsh#30). Keep the paired rejection and the existing list-index success as controls.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-15 · P3 · Archive-based consumer route with URL and hash is unverified

- **Area:** Consumer exports
- **Where:** docs/consumer-export.md:39-44; TODO.md (previous open work)
- **Problem:** Exports use relative path dependencies, which suits a vendored consumer of a private development repository. Fetching immutable archives with URL plus hash needs a public artifact host and has not been exercised.
- **Recommendation:** Once a public artifact host exists, publish one exported package, fetch it by URL and hash from a separate consumer, and document the route in docs/consumer-export.md.
- **Fix with:** none
- **Effort:** M

### BPOZ-17 · P3 · Curated lint-rule backlog for imported sources is unfinished

- **Area:** Lint gate
- **Where:** docs/lint.md; TODO.md (previous open work)
- **Problem:** The root lint gate enables a reduced rule set. The imported sources have not been brought under the full curated rule set, so the gate cannot be tightened yet.
- **Recommendation:** Work the rule backlog per package, then tighten the root rule list in one reviewed change with a before and after finding count.
- **Fix with:** none
- **Effort:** L

### BPOZ-18 · P3 · Documentation covers four packages with placeholder source URLs

- **Area:** Docs
- **Where:** build.zig:123-141; docs/consumer-export.md
- **Problem:** The docs step registers stdx, aho-corasick, bencode and http with https://example.invalid source URLs and the rev label integration. It does not document the 24 exported packages or point at their real source locations.
- **Recommendation:** Register the exported packages with stable repository URLs and rev labels, update the measured acquisition figures after the export correctness work, and keep docs/consumer-export.md aligned with the generated set.
- **Fix with:** none
- **Effort:** M

### BPOZ-23 · P3 · Standalone encoding benchmark still uses the old Zig optimize enum

- **Area:** Auxiliary verification
- **Where:** libs/encoding/bench/build.zig:11-15; scripts/aux-check.sh
- **Problem:** ./scripts/aux-check.sh --allow-fetch encoding-bench acquires its pinned dependencies but fails to compile build.zig with Zig 0.17.1. There is no field named ReleaseFast in lang.Optimize. The separate encoding-comptime check passed 120 tests.
- **Recommendation:** Port the standalone benchmark to the repository compiler pin while preserving its optimize option and prove that the auxiliary lane installs the benchmark driver.
- **Fix with:** none
- **Effort:** S

### BPOZ-106 · P3 · libs/sys lacks XSH's partition writers, block-device discovery and supervisor loop

- **Area:** XSH campaign Z6
- **Where:** libs/sys/README.md (Differences from XSH); libs/sys/src
- **Problem:** Device storage commands carry wire layouts and validation but no partition writers, fake-fixture replay or block-device discovery, and the Landlock/PID1 helpers do not fork, exec or own the supervisor's wait loop.
- **Recommendation:** Implement the operations the zxsh target's Linux scenarios call, cross-compiled and fixture-tested from macOS, and close runtime evidence on a real Linux host with the named capability.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-120 · P3 · zxsht's time limit stops nested scripts but not a test's own code

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/main_xsht.zig runFile; apps/zxsh/src/eval.zig runTest; XSH docs/TESTING.md 'default native timeout'
- **Problem:** zxsht kills a nested test.run_script/test.expect child at the test's 120 s limit, but a test whose own code loops forever, or a top-level run child, holds the runner indefinitely. XSH cancels the test at its limit, reports outcome timed_out with the limit, and supports test.timeout.
- **Recommendation:** Give the evaluator a cancellation checkpoint at loop back-edges and calls that fails the test with XSH's timed_out outcome and event detail, cancel run children through the same owner, then implement test.timeout; witness each with a native test whose recorded outcome is timed_out.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-123 · P3 · zxsht test reports an invalid test file as a rejected file, not a failed case

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/main_xsht.zig runFile; target crates/xsht/src/xsht/test.rs discover_native_test_entry
- **Problem:** When a test file fails to parse, check, or pass check.test-top-level, XSH's test runner reports one failed case whose id is the file path, prints the diagnostics under `failures:`, and exits 1. zxsht emits a file_rejected event, prints the diagnostics to stderr and exits 2. No native test file at the target is invalid, so the native comparison does not see it, but any script driving `xsht test` on a broken file does.
- **Recommendation:** Report an invalid test file (not one refused as zxsh.unsupported) as XSH does: one case_finished event with outcome failed and the file path as case id, the same output layout and exit 1. Witness with an authored paired case for a test-top-level and a type error file.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-124 · P3 · zxsh has no cli subcommands

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/parser.zig (`cli subcommands` refusal); XSH docs/SPEC.md cli entries; tests/xsh/signature-cli-subcommands.xsh
- **Problem:** The unchanged tests/xsh/signature-cli-metadata.xsh checks and its invalid Path default test matches. Its seven other tests reach the nested cli subcommands and cli signature metadata refusals. Single entries already parse basic options, help and usage errors (BPOZ-116).
- **Recommendation:** Add cli subcommand declarations, dispatch, per-subcommand help and usage errors as the reference does. Accept with the existing tests/xsh/signature-cli-subcommands.xsh CLI forms through authored paired cases and no remaining cli subcommands label in the closing set. Support the signature metadata exercised by the unchanged tests/xsh/signature-cli-metadata.xsh.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-126 · P3 · Z2: own the frontier labels no other ticket covers

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/parser.zig, check.zig; docs/roadmap.md "Z2 gap owners"
- **Problem:** Some frontier labels fall outside every Z2 ticket's scope. Today they are `this regex pattern` (patterns the regex matcher does not implement, such as `(?i)`), `regex equality` and this `$` expression. None appears in a Z2 closing-set file at b8319c10. BPOZ-122 owned such labels and is closed.
- **Recommendation:** Own every label the gap-owners table does not assign. When one appears in a closing-set file, move it to the ticket whose scope covers it or implement it here against Rust XSH at the target with paired cases. Accept when no closing-set file carries a label this ticket owns.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-136 · P3 · zxsh: Unit values as data (Unit?, List[Unit], Unit arguments)

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/types.zig:244-247, verify.zig:103,160,359, infer.zig
- **Problem:** Rust XSH types Unit as an ordinary value: `pure maybe(flag: Bool) { if flag { unit() } else { null } }` infers `Unit?`, and `pure box(value) { [value] }` accepts `box(unit())`. zxsh's typed IR rejects Unit in optionals and lists, and the verifier rejects Unit parameters, Unit value flow and Unit-call destinations. BPOZ-132 refuses these uses by name as `zxsh.unsupported` (a Unit value used as data).
- **Recommendation:** Give Unit a value representation in the typed IR and verifier (a zero-size value with a destination), then drop BPOZ-132's refusal. This changes the IR/verifier contract, so land it with verifier unit tests for each newly admitted shape. Start only when a closing-set file's frontier row names the refusal; until then it blocks nothing.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-139 · P3 · zxsh accepts generic calls past Rust's indexed-build materialization work bound

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/infer.zig, lower.zig; Rust src/runtime/eval/indexed/full/verify_schemes.rs:258
- **Problem:** Rust XSH rejects a generic call whose type materialization exceeds a work bound, separate from MAX_TYPE_DEPTH: 119 literal `let vN = [vN-1]` layers followed by one `let v119 = wrap(v118)` through `pure wrap(x) { [x] }` exits 2 with `err[compact.indexed-build]: indexed IR could not encode full_ir_verification: generic call type materialization exceeds its work bound`; the 120-layer literal chain alone exits 0. zxsh exits 0 for both.
- **Recommendation:** Read Rust's work-bound formula at verify_schemes.rs:258 and refuse by name (zxsh.unsupported) any instantiation that exceeds it, unit-tested at the boundary. Reproduce with the generator in this ticket's problem against the target xsh. Start when a closing-set file's frontier row needs it, or with the Z2 gate review's findings. Upstream: laputa-systems/xsh#18 (the bound fires on `len()` over a 59-deep list at xsh 84c0f6dc, 67 at the pinned target, with an internal-stage diagnostic at 1:1) and laputa-systems/xsh#19 (the depth-257 inferred chain reports stream provenance in stream-free code). zxsh matches the pinned target until the pin moves.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-155 · P3 · parity selection hangs on an absolute local fixture path

- **Area:** zxsh parity runner
- **Where:** scripts/zxsh-parity.py, load_selection and TargetTree.project
- **Problem:** A custom selection with local:/absolute/path/to/an-existing-case.xsh spins in project discovery before either executable starts. posixpath.dirname('/') returns '/', so the loop never reaches its empty-directory exit. This occurred while comparing an extracted upstream CLI example.
- **Recommendation:** Reject absolute fixture paths at selection load with an actionable diagnostic naming the row. Verify that a relative authored case still runs and an absolute case exits with setup status 2.
- **Fix with:** root-cause
- **Effort:** S


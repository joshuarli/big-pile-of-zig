Prefix: BPOZ
Next: 156

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.

### BPOZ-150 · P1 · Z2: test helper argument forms

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig and eval.zig, the `test` module helpers; Rust's test module (src/modules or src/runtime test helpers) and docs/TESTING.md
- **Problem:** The native runner supports named temp helpers and script assertions. All eleven unchanged yield-delegation.xsh tests pass. Iterating and delegating through opaque stream parameters requires the error effect, and callers must allow the effects of creating their wrapper streams. Collect on an existing cursor shares its state and returns no rows after an early consumer closes it. Direct loops evaluate fixed producer arguments once, including inline child cursors and shared list snapshots. Typed failures preserve the variant while closing a delegated child before its parent. Delegated Path.lines now opens once, reads UTF-8 lines on demand, and closes at EOF or consumer exit. Its success and failure diagnostics match pinned XSH. test.expect and test.run_script accept one argument per Str or Path value, including typed aliases and mixed lists. test.run_xsh keeps its List[Str] script_args contract. The formerly masked lowering-coverage tests for mixed map keys and nested declarations pass. All eight unchanged main-callable-path.xsh tests pass. An explicit call terminating through a top-level exit can infer proc main parameters and pass fixed arguments and an argv spread. A defaulted optional RelPath parameter preserves absent arguments and checks supplied argv at both implicit dispatch and explicit spread calls. Implicit inferred main can fail indexed IR verification when it reads a typed rest parameter at the pin and on the Rust fork tip (https://github.com/laputa-systems/xsh/issues/42).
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
- **Problem:** List, Map, Record and Set literals, indexing, slicing, destructuring and element assignment are unsupported; collection and path expressions are the first unsupported construct in 137 of the 493 unchanged XSH files the Z1 sweep refused. Computed string indexing on a statically shaped record can fail in the pinned Rust verifier (laputa-systems/xsh#33). An erased Record parameter supports string keys. Set[Int] has a distinct checked representation and supports set.from for List[Int], type-annotated empty construction, membership and equality. The sum stage consumes distinct values in ascending Int order. Other Set operations and item types remain open. Map brackets return a value directly or fail with map-missing, and Map.get keeps returning a Result. A reduce-by projection can group by Str and combine Int, Float or same-shape numeric records with sum, or Int and Float with min or max. An explicit ? can unwrap the projection record. In numeric-aggregate-regressions.xsh, live_and_fused_overflow now reports a multi-worker par-map callback in par-map |> flat-map |> reduce-by. It needs the bounded worker partition and ordered partial-map merge, including overflow in a worker or in the merge.
- **Recommendation:** Add collection values with XSH value semantics (an update copies; earlier aliases keep their contents) through check, indexed IR, verification and execution. Accept when no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table, and the value-semantics witness in docs/roadmap.md passes through ./zig build zxsh-parity.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-108 · P2 · Z2: zxsh has no methods, field access or postfix operators

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/parser.zig parsePostfix; XSH xsht api summary (204 methods on 22 receivers)
- **Problem:** In the initial sweep, a method call, field access, index or postfix ? was the first unsupported construct in 53 unchanged XSH files. Str and Bytes now support ends_with with a suffix of the receiver type. Other unsupported suffixes remain in the frontier. An inferred len() specializes to Bytes byte length. Standalone sort exposes fs.children and fs.children with named arguments in stdlib/fs_children.xsh. A scalar type expectation can supply the schema for a propagated zero-argument Any.require, including a typed if-let value. The unchanged annotated and inferred names test in full-inference-record-get.xsh passes. A constant key preserves a record field type through indexing and get. A named field argument, a literal one-field spread, and imported const keys work. A nullable record binding or call result can skip get and its key expression, and a Result receiver propagates before calling get. All four unchanged full-inference-record-get.xsh cases pass, including the typed module parameter case covered by BPOZ-147. Guarded yield in sugar-conditionals.xsh exposes a nullable Str.trim call after a yielding null branch.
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
- **Problem:** Broad Results and one-variant typed error families support propagation, lazy fallback for broad Results and a two-arm typed match. Deferred cleanup preserves an existing typed error. A Result with a Str error type supports contextual construction, same-type propagation, and equality, including through an inferred callable. Multi-variant families, general match patterns and retry still block Z2 consumers. Result match statements can bind Err(name) in either arm order. The binding exposes Error.message for an ordinary Result and preserves Str for Result[T, Str]. A named AssertionError type remains unsupported. Newly exposed matching, assertion-type and expression-arm gaps are recorded with their owners in the Err-binding commit. A typed Result can use Unit as its success type. A typed error constructor can supply every field by name, in written evaluation order. The unchanged assertion test for nominal narrowing now passes. An expression-valued try can capture a propagated Result or an aggregate producer failure after cleanup. A scalar, Unit, or Result success value is preserved. Nested recovery and remaining try statement forms are open. Lists of Str-backed Results compare element by element, including callback outputs that preserve the Result as data. An inferred proc that propagates Str specializes the success type in Result[T, Str]. A direct positional Str Result call propagated inside a single-expression try handles its error effect and retains the string after cleanup. Mixed failure types and broader proc calls in try remain open. Fold exposes an additional match refusal in stdlib/streams.xsh. The two remaining stdlib/fold-callbacks.xsh cases also require matching typed errors. The one-worker par-map slice exposes match and is-pattern gaps in par-map-stop.xsh and ssh-session.xsh, and a proc call in try in stdlib/stage-result-contracts.xsh. Bare Err(name) and Err(_) conditionals and loops recognize ordinary and typed Result failures. The unchanged generic-optional-returns test passes and preserves the error payload inside an Optional. Nested failure patterns with variant fields remain open. The is Ok(_) and is Err(_) tests accept ordinary and typed Results and evaluate their subject once. Binding a name in a constructor test reports check.pattern-test-binding. Calls whose ordinary Result is stored or tested retain assertion and schema failures. An immediate question mark keeps the original failure location and call path, while propagating a stored error reports the later use. An inferred Unit proc can supply Result[Unit] to an annotation or a constructor test. The unchanged empty_proc_success and non_tail_concrete_bool cases now pass.
- **Recommendation:** Implement errors with XSH's propagation boundaries, error identity and precedence. Accept when no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table, and the cleanup-order and error-precedence witnesses pass.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-111 · P2 · Z2: zxsh lacks effect lists, inference and full parameter forms

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig; XSH docs/SPEC.md 5, 9.2, 9.6
- **Problem:** Effect lists are unsupported (first in 46 refused files), as are untyped parameters with inferred types, defaults, named arguments and rest parameters. A trailing when or unless guards a fail statement. A proc with an inferred signature can infer its success type alongside ordinary failure returns. The unchanged generated named-argument order and cleanup test passes.
- **Recommendation:** Add effect lists and effect checking, local and parameter inference, and the parameter forms. Accept when no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table, with the unchanged effect and inference snippets passing through the paired runner.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-112 · P2 · Z2: zxsh cannot load modules

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src; XSH docs/SPEC.md 3.3, 4.9; src/loader.rs, src/project.rs
- **Problem:** Implemented: use/export, resolution beside the importer, through XSH_MODULE_PATH and the entry's project roots, doc-comment and top-level rules, cycle rejection, one program checked before effects, module initialization order, multi-file diagnostics and call paths. Remaining: `export use`, module-qualified types and error families (`alias.Type`, alias identity of types and errors), `module.load`, and the native tests' support modules, which need features beyond modules. In callable-aliases.xsh, test_callable_alias_retains_checked_module_projection_signature now reaches plugin.get on a loaded module and reports check.unknown-method on Record (the diagnostic mismatch is tracked by BPOZ-140). The aliased loaded export is still unsupported.
- **Recommendation:** Implement module resolution beside the importing file, XSH_MODULE_PATH and project roots, checked as one program before effects. Accept with the module fixtures and the alias-identity witness.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-113 · P2 · Z2: zxsh has no managed resources or cleanup

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src; XSH docs/SPEC.md 4.11, 8.7, 10.4, 11.8; crates/xsh-registry/src/managed_resource.rs
- **Problem:** Lexical defer blocks and SQLite with scopes run cleanup on scope exit, returns, loop control and language failures. Shared SQLite handles track close state. Conditional errdefer, deferred expressions and additional managed resource types remain open. The one-worker par-map slice exposes a deferred expression in par-map-stop.xsh.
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
- **Where:** apps/zxsh/src/{check,lower,eval,verify}.zig; XSH docs/SPEC.md streams; tests/xsh/yield-delegation.xsh
- **Problem:** Explicit streams support lazy iteration, list splices, direct child delegation, and child-first deferred cleanup. Procs can bind a zero-argument producer to a local cursor. Zero-argument producers can yield record literals and feed table.print directly, with configuration before the first pull and cleanup before rendering. A positional zero-argument record producer with an explicit empty effect clause can pass its cursor to an inferred proc parameter consumed once by table.print. A direct zero-argument Int producer supplies sum. Overflow closes the producer before a later pull, and the unchanged live overflow case passes. Direct aggregate producers accept fixed positional parameters and evaluate them before the first pull. The fused overflow case in numeric-aggregate-regressions.xsh no longer reports `this stream producer call`. Direct aggregate calls infer yielded types and specialize fixed positional producer parameters per call. The full-inference-producers.xsh frontier now exposes `this e" string literal` (BPOZ-108) and `this inferred stream parameter` (rest or default, BPOZ-125). The full-inference-stream-effects.xsh frontier now exposes `a generic function used as a value` and `calling a local value` (BPOZ-135) and `a stream in a callable signature` (BPOZ-125). General pipeline stages and producer combinations remain open. Direct zero-argument producers also support min and max, closing before returning the selected value or empty-stream failure. A fixed positional producer may supply an inferred callable parameter consumed once by sum, min or max. The caller owns the cursor, evaluates arguments before pulls, and runs cleanup before returning from the call or reporting overflow. A named producer followed by take(Int) can supply an aggregate. A nonpositive count skips startup, and a positive limit closes the producer as soon as the aggregate reaches it. An aggregate producer can propagate a Result[Unit, Family] whose variants have a Str message. Failure runs cleanup before reporting the error with the producer call site. An enclosing try can recover the producer error after unwinding the producer and call scopes, preserving its kind and message. A named direct producer can feed reduce-by and runs its cleanup before reporting overflow, without another pull. A named direct producer can feed map and specialize its yield type within an inferred proc. A map followed by take stops at its callback limit, then closes the producer. General stream parameters, cursor values, and additional pipeline consumers remain open. The unchanged yield-delegation.xsh file passes 5 of 11 cases. An exported stream can be called through a static module import. Direct collect accepts its fixed positional arguments and specializes both the producer and its yielded item type. The unchanged exported scheme and import order tests pass.
- **Recommendation:** Add stream definitions, `yield`, `yield @stream` delegation and the stream consumption the closing-set files use, with XSH's laziness, ordering and diagnostics; probe each against Rust XSH first. Accept when no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table, with authored paired cases for definition, yield, delegation and early exit matching through the paired runner.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-135 · P2 · Z2: parameter inference increments after BPOZ-132

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/infer.zig, check.zig, lower.zig; Rust src/sema/constraints/*, guarded_requirements.rs, callable_application.rs, recursive_components.rs
- **Problem:** Private defaults support projections from imported constants, and forward pure calls resolve in declaration scope. Concrete requirements cover inferred equality and ordering, Int addition, subtraction with one concrete numeric operand, unary negation, direct UInt-return division, record field reads and simple writes, typed-map keys, display through null guards, and inferred ?? with Int or Str defaults. The unchanged compound-append and mutable-row-flow consumers pass. Typed bindings can read a guarded field after a sibling write. Specialized present, optional, and null inputs can initialize a nullable local binding or fill a fixed nullable parameter under a direct null guard on a local binding, or unconditionally. Named optional pattern bindings project inferred local payloads. Guarded record fields and list indexes handle typed Optional and Result receivers. Inferred Path receivers support parent and normalize. RelPath remains a BPOZ-109 type gap. Inferred Str and Bytes receivers support byte_at, trim and count_lines. For a bare inferred local, byte_len fixes the receiver to Str. Pure functions with fixed positional parameters specialize direct self-calls using one signature per concrete instance. Mutually recursive pure functions with fixed positional parameters infer together when operations resolve within the component. Self-recursive procs return independent Result instances and preserve nested typed Results with a declared error family. The unchanged nested mutable-capture case now passes. The recursive nested-Result case now passes with the Str failure type and equality support from BPOZ-110. A proc self-call used as a statement constrains its success type to Unit. A value-producing if-let can join an inferred branch with its concrete sibling when a function has a declared return. Mutually recursive procs with fixed positional parameters share provisional results and propagate peer effects. zxsh reports the primary effect violation at the same source call as Rust, which also emits unresolved Stream provenance diagnostics. Recursive callback effects now follow applications of mutually recursive procs with inferred effects. Other shared open requirements remain open. Binding the propagated Unit result of an already-rejected recursive call can add a redundant unsupported diagnostic. Argument conflicts spanning several functions can report in a different order than Rust and miss its secondary local-inference diagnostic. A literal null in a direct self-call can establish a nullable parameter with independently specialized payloads. The unchanged acceptance and non-null-method rejection tests pass. Nullable bounds from null expressions or peer arguments, unanchored recursive returns, and Recursive callback branches can complete with an ordinary Result. Other unresolved requirements remain open. An Int index projects the element type of an inferred List, and addition to a recursive result can constrain that element to Int or Float. Float operands also anchor inferred addition and multiplication. The unchanged recursive indexing test passes. An inferred index key and the inferred Map index domain remain open. An immutable alias of a named pure function or proc preserves separate instantiations, named and rest arguments, captures, and proc effects. Aliases can also select an export from a static import without a module contract by field, indexed constant string, or a constant-string get with propagation. Proc exports of statically imported modules now infer through direct calls and immutable aliases, with specialized effects and results. Entry-module proc exports still require parameter annotations. An inferred callback parameter used with zero or one positional argument can receive a named function in a positional call at top level or inside a proc. Closed callback targets with inferred effects contribute those effects per application and checked caller, with explicit bounds checked after effect inference. Generic pure and proc callbacks without deferred requirements other than display conversion specialize independently between applications, with one signature for repeated uses of the same parameter in an application. The unchanged monomorphic callback and statement classification tests pass. Pure statement callbacks require Unit, including inside a loop over an inferred List. Inferred len resolves List and Map. Iteration over other inferred collections remains open. Statement callbacks in Result-returning procs propagate ordinary Result[Unit] failures. An unannotated proc that checks with a Unit completion and needs no error effect supplies Result[Unit] at a callback invocation. Ground proc return inference outside callback applications still has gaps. The ? operator also propagates ordinary Result failures from an inferred callback. In an inferred proc, a callback call at the end of an ordinary if branch or body returns its ordinary Result or wraps a plain return value. Recursive calls can forward a callback unchanged in the same parameter slot. Inferred functions and unbounded procs can forward callback parameters to other inferred callables. An explicit caller effect bound rejects forwarding into a proc with inferred effects. All four unchanged full-inference-operation-boundaries tests pass. A single map stage over a nonempty list literal can complete its enclosing function with a return, preserving eager list evaluation and cleanup. An eager sort consumes a returning map over a proven nonempty source before its options and later take. Immutable List aliases and literal splices preserve source proof. A possibly empty sorted input and a direct take(0) report the relevant inference diagnostics. A count stage after a returning map yields zero on empty List input and completes the enclosing callable on nonempty input. Empty immutable local Lists can acquire an element type from later constraints in an inferred body, or report check.local-inference at the initializer when unresolved. The nonproducing-pipeline native test passes. A map block can run straight-line statements before its final expression or return. An expression produces a List and receives ordinary ignored-result checking. Effects inside a returning block still have to be permitted. The unchanged effect-permission test passes. A producing sort consumes the map before evaluating its options and supports Int, Str, Bool, and Path keys, including their resolution per generic call. All four unchanged generic-pipeline-completion cases pass with the Str Result failure type and equality support from BPOZ-110. The unchanged null-comparison case in full-inference-relational-constraints also passes. The table.print stage renders lists with a concrete record item type, including explicit columns, missing fields, width-based wrapping, and source evaluation before configuration. Table stages check inferred record or list input separately per call, with the same non-record and Any diagnostics as the reference. The native test harness uses Str.ends_with (BPOZ-108). The stage accepts a direct record producer and runs its cleanup before output. A matching zero-argument record producer can supply an inferred table proc, which consumes the cursor after evaluating options. Both unchanged generic-pipeline-table cases pass. The generic-pipeline-aggregates slice starts with Int list sum, including empty lists, checked overflow, and list or element constraints applied to inferred calls. In numeric-aggregate-regressions.xsh, recognizing sum exposes two BPOZ-125 gaps under the live and fused overflow test, a stream without an item type and calling a stream before stream execution is supported. Scalar list min and max support direct propagation, exact empty-stream failures, and per-call item constraints. The unchanged generic aggregate domain test passes. An extrema stage can project the item type of an inferred List. An all-null literal takes List[Null] in this input position. The unchanged aggregate null-item test passes. Other all-null literals still need contextual typing in checked-producer-contracts and full-inference-null-arguments. Extrema compare statically sortable record fields recursively, in field-name order. List and Result items tie, selecting the first for min and the last for max. Direct zero-argument Int streams feed sum with checked addition and cleanup. The unchanged live overflow case passes, and its fused companion still needs BPOZ-125 stream-call support. Parenthesize an aggregate pipeline before using it as a binary operand. A Result[List[Int], Str] input feeds sum directly or through an inferred parameter. Ok supplies its list and Err reports the pinned stream-stage failure. Set[Int] supplies sum directly and through an inferred parameter, accumulating each distinct value in canonical order. Direct zero-argument streams supply min and max using the same selection order and empty-stream failure as a List. A propagated aggregate result can use optional parentheses as a binary operand. Direct aggregate producers can accept fixed typed positional arguments, with written evaluation order and checked UInt conversion before the first pull. Record extrema compare fields of type Any by their runtime values. Mixed runtime kinds compare by type name, and enum tags retain their identity through Any. Inferred multi-operand list literals with Any record fields remain refused because a combined application can fail compact.indexed-build at the pin. XSH master at 4f2e72b1 reports the MinMaxItem type-domain diagnostic for that reproduction. A direct producer can infer its yielded item and fixed positional parameters per aggregate call. An inferred pure function or proc can consume a positional stream parameter once with sum, min or max and specialize separately for list and stream inputs. Ordinary Result matches can inspect an aggregate failure message through Err(error). A take limit can restrict a named producer before an aggregate or before passing it to a once-consuming inferred parameter. In generic-pipeline-aggregates.xsh, this reveals Result propagation in a try block, Err, typed Result with Unit success, error construction and match-subject support (BPOZ-110), plus the fallible producer body (BPOZ-125). Try now recovers propagated aggregate errors after cleanup and preserves an ordinary Result returned as the success value. All three unchanged generic-pipeline-aggregates.xsh cases pass. Four of the five unchanged numeric-aggregate-regressions.xsh cases match. Its remaining pipeline label is the concrete fused worker reduction (BPOZ-107). The unchanged reduce-by callback propagation test also passes. In generic-pipeline-callbacks.xsh, map can use a named pure function or proc and immutable alias chains, including defaults, rest parameters, captures, and inferred applications. List results preserve Result items. A map .field callback projects the field. The unchanged callable-aliases stream stage test passes. A List source can take a limit before or after a map. A named producer can map into a List and accept a trailing limit, including when both producer and caller specialize separately for Int and Str. The unchanged stepped, skipped and mapped_stream definitions and assertions match in the callback fixture subset. A where callback requires Bool, and flat-map appends a List per item. An adjacent map, where and terminal flat-map run in pull order. The any and all stages require Bool, short-circuit its source and close a live producer before returning. The unchanged predicate callback contract passes. The unchanged generic-pipeline-callbacks.xsh now passes, including a late callback failure that closes the stream before try returns the original string. The unchanged generic-pipeline-folds.xsh passes. A closed List or named producer supplies fold and reduce with a checked two-parameter callback and one initial value. Initial values can use positional, init:, or single-field spread syntax. Leading take bounds collection before initialization, and accumulator data may itself be a Result. The unchanged tests for explicit callback propagation and rejection of implicit Result lifting also pass. The unchanged generic-pipeline-key-domains.xsh passes. Sort accepts Int, Str, Bool, Path and records with sortable fields. Sort-by uses a field, block or named callable and retains input order on ties. Count groups Int, UInt, Str and Bool keys by their text. Standalone sort drains a live source before configuration, while sort-by configures before its first live pull. Closed private procs ending in a sort pipeline can infer their Result. The unchanged generic-pipeline-keys.xsh passes. Group-by and unique-by compare whole key values, including Str-backed Results, and preserve first-seen order. A failing key callback closes a live source before another pull. The unchanged generic-pipeline-parallel.xsh passes. One-worker par-map eagerly buffers its source, validates an explicit positive worker count, and rejects direct captured writes. Identity callbacks accept any positive worker count. The unchanged generic-pipeline-reduce-by.xsh passes. Reduce-by specializes key and value projections per application, converts Int and Bool keys, and evaluates mode and jobs options in source order before pulling. It preserves list-bearing record sums and Result-valued groups. The non-Unit statement-result rejection in statement-value-contracts.xsh also matches. Both unchanged generic-pipeline-adapters.xsh cases pass. Text lines preserve text, bytes chunks preserve Bytes, and JSON line decoders preserve typed items through checked mixed-segment json.get paths. Adapters reject placement after another structured stage. The schema gap in checked-producer-contracts.xsh remains BPOZ-109. General JSON codec calls and json.get with additional arguments remain BPOZ-108. The unchanged generic-pipeline-shapes.xsh passes with count and byte batching, fixed-seed shuffling, List, Set, Result and stream zip, and checked repeat and range. Zip drains the right side before pulling the left. The fixture uses List-valued try recovery and a direct ordinary Result proc propagation (BPOZ-110), plus Str sets (BPOZ-107). Str sets expose an existing callable mismatch in full-inference-membership.xsh (BPOZ-140) and unsupported methods in local-inference.xsh and stdlib/set.xsh (BPOZ-108). Both unchanged inferred-sort-keys.xsh tests pass. A declared List result supplies the type of a mutable empty list that feeds the tail sort, preserving nullable siblings and Any fields across appends. An implicit key block can project the current item inside its result record. The unchanged generic-pipeline-observers.xsh passes. Named, aliased and inline observers accept Unit or Result[Unit]. Tee forwards the original item and takes a live limit before the next pull. Typed callback failures close the live stream and retain the failure message and variant across try. In statement-value-contracts.xsh, the newly recognized error pattern exposes more try and typed propagation requirements under BPOZ-110 and a nested ignored-result rejection under BPOZ-140. All five unchanged generic-record-field-guards.xsh tests pass. Mixed Boolean assertions preserve evaluation order and report the failed comparison. Named guard-let bindings retain the success payload and its field proof after a diverging failure branch. Result and Optional guard failure bindings remain open under BPOZ-110. In branch-mismatch.xsh the separate-diagnostics test passes, and the other test needs scalar match (BPOZ-110). In checked-producer-contracts.xsh the typed list conditional still needs contextual list typing. A known Str operand anchors inferred string addition in either operand order. The unchanged generated alpha-name and type-shape test passes. A private proc default can infer its parameter type in declaration scope, and the default expression is checked against the proc effect clause. The unchanged generated default and cleanup test passes. The unchanged generated named-argument and cleanup test passes. Exported streams now reach direct collect through static imports (BPOZ-125). All four unchanged full-inference-generated.xsh tests pass. cli.parse with empty argv accepts closed scalar default descriptors, including named constant schemas. An Int operand anchors inferred multiplication in either order. In rank1-inference.xsh the generated type-shape case now passes, which exposes inferred addition and multiplication where both operands are unbound. The default-parameters.xsh test bodies expose propagation, named spread and method requirements alongside a separate effect diagnostic (BPOZ-140). In full-inference-pattern-guards.xsh the newly observed refusal is an empty list without a declared type, alongside a callable-mismatch diagnostic divergence (BPOZ-140). In full-inference-procedures.xsh a Result-returning inferred callback is now refused explicitly under BPOZ-135. All four unchanged full-inference-projected-fallback.xsh tests pass. A null guard on the same immutable argument field can satisfy an inferred Str field projection without narrowing sibling fields. A field used with byte_len fixes the projected type to Str. The direct field condition also unblocks all three record-field-arithmetic.xsh tests and exposes additional inferred spreads, stores and operators in full-inference-equality.xsh and full-inference-pattern-guards.xsh. Other aggregate item and source shapes remain open. User-defined failure types in callbacks, forwarding through an explicitly bounded callee, generic targets with deferred operations other than display, callable storage and module lookup by runtime key remain open. Other guarded payload uses, compound inferred field writes, arithmetic and storage, remaining proc parameter forms, and methods remain open. The pinned Rust compiler reports compact.indexed-build for an unanchored null default (https://github.com/laputa-systems/xsh/issues/34) and panics when a default calls an inferred identity function (https://github.com/laputa-systems/xsh/issues/35). The pin also reports compact.indexed-build with “guard local payload disagrees with its actual source” when a non-null guard on an inferred UInt? field is followed by a read into an Int binding (https://github.com/laputa-systems/xsh/issues/38). Initializing a named UInt? local with an inferred value fails compact.indexed-build in pinned Rust XSH for Int, UInt and null inputs (https://github.com/laputa-systems/xsh/issues/39). The pinned Rust compiler reports compact.indexed-build when a generic Path transform or trim result is passed to another inferred call, even through a local binding (https://github.com/laputa-systems/xsh/issues/40).
- **Recommendation:** Work these as slices in order; each lands with all checks green and drops named refusals as it goes. (2) Order independence: check a function on demand at its first forward reference, in its declaration's scope, and refuse a body that reads a global not yet checked (full-inference-order, operation-boundaries). (3) Procs with the Result[T, Error] envelope and a finite effect contract, and defaulted parameters without a type, check.infer-param (full-inference-deferred-effects, generic-proc-bare-returns). (4) The requirement framework, solved after the body: equality, Display conversion, arithmetic, ordering, negation and store-value first, with codes as Rust check/args.rs:349-388 and operator choice in the instance overlay (full-inference-uint-arithmetic, full-inference-result-storage, full-inference-equality). (5) Row variables and field requirements (full-inference-equality, inferred-compound-list-append, full-inference-row-flow). (6) Known-arguments, non-null guards (guarded_requirements.rs:84,349), the ?? fallback, optional chaining and nullable storage bounds (full-inference-order, deferred-fallback, projected-fallback, guarded-row-null-input). (7) Method families and single-receiver anchoring (generic-path-transforms, operation-boundaries test 1). (8) Recursive components (decl.rs:1225-1279), callbacks, generic functions as values, and iteration (null-arguments, operation-boundaries tests 3 and 4, generic-pipeline-*). The order follows from the frontier rows for these files. Re-pick each slice's consumer by the closing-set rule when it starts.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-147 · P2 · Z2: module types and module.load(...).require

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig, parser.zig and the module loader; Rust src/sema and the module stdlib
- **Problem:** Static imported contracts and dynamically loaded scalar pure exports run. The private module capture and static stage contract cases pass in their original test files. Dynamic calls accept named arguments. Broader export signatures, rejected child diagnostics, and general callable values remain open. The other test-stage-runner.xsh case needs process helpers. The remaining private-pure-inference.xsh cases need parameterized recovery, empty-list inference, stored Results and further match patterns. Static imports and dynamically loaded modules now satisfy contracts with required and optional value exports. Typed fields preserve the declared contract type, including nullable widening. A loaded value can be read by dot, constant-string index, or propagated get. An absent optional export produces a missing-field error and a present null remains a value. Loaded constants and bindings remain tied to the original module version after reload. Fixed pure and proc parameters accept loaded handles checked against the same named value-only contract. Other module parameter shapes and general callable projections remain open. constant-key-projections.xsh now reaches test.error_kind, record width, named spreads, and projected callable use. All four unchanged full-inference-record-get.xsh tests pass.
- **Recommendation:** S0 checks static module satisfaction and exact contracts. S1 loads and verifies the child and its imports, checks pure Str/Int/Bool exports, and evaluates omitted defaults in the callee. Concrete parameter names and default presence must match; default expressions may differ. Reload when the resolved import closure changes; existing handles retain their version. Keep the missing, mismatch, exact, load failure, import reload and default witnesses passing. Test both original consumers unchanged. General callable values (S2) require a representation decision under BPOZ-112, now exercised by callable-aliases.xsh. Pinned Rust issues laputa-systems/xsh#21, #22 and #23 cover child error locations, callable exports and inferred defaults.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-151 · P2 · Z2: iterate a lazy integer range

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig and lower.zig, for loops; XSH src/sema/check/call.rs and src/runtime/value.rs
- **Problem:** Direct integer range loops run. Seven of the 24 unchanged tests/xsh/default-parameters.xsh cases match, including inferred prepared CLI options and computing defaults only when an option is omitted. Remaining cases exercise callable aliases, delayed effects, streams and other parameter forms.
- **Recommendation:** Support direct for iteration of the builtin range with the pinned Rust bounds, direction, and evaluation order, then run default-parameters.xsh unchanged. Record any unmasked labels under their existing owners. Standalone streams are tracked by BPOZ-125.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-152 · P2 · Z2: collect yielded values into a list

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/ast.zig, parser.zig, check.zig, lower.zig; XSH docs/SPEC.md 6.9 and src/sema/check/collect.rs
- **Problem:** Four of the eight unchanged full-inference-metamorphic.xsh tests pass, covering alpha-renamed integer addition, transparent generic aliases, argument evaluation order and capture cleanup. The remaining cases exercise CLI parsing, exported streams and pipeline consumers.
- **Recommendation:** Run the full eight-test consumer unchanged as its owners land the remaining features. Direct collect blocks are supported. Remaining collect inference work includes contextual list types through value branches and leading empty list splices.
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

### BPOZ-126 · P3 · Z2: own the frontier labels no other ticket covers

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/parser.zig, check.zig; docs/roadmap.md "Z2 gap owners"
- **Problem:** Some frontier labels fall outside every Z2 ticket's scope. Today they are `this regex pattern` (patterns the regex matcher does not implement, such as `(?i)`), `regex equality` and this `$` expression. None appears in a Z2 closing-set file at b8319c10. BPOZ-122 owned such labels and is closed. The one-worker par-map slice exposes the wait form in par-map-claim.xsh and resource-ownership.xsh.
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


Prefix: BPOZ
Next: 168

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.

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

### BPOZ-107 · P2 · Z2 collection values and alias-preserving updates

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src; XSH docs/SPEC.md 4.5, 6.4, 6.6, 7
- **Problem:** Implemented: lists, maps, records, typed sets, indexing, slices and value-preserving updates. Map brackets fail with map-missing for an absent key, while get returns a Result. Remaining: frontier-owned collection forms, computed record indexing subject to the pinned verifier (laputa-systems/xsh#33), and multi-worker par-map partial aggregation in numeric-aggregate-regressions.xsh.
- **Recommendation:** Acceptance: no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table, and the value-semantics witness in docs/roadmap.md passes through ./zig build zxsh-parity.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-108 · P2 · Z2 receiver methods and postfix composition

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/parser.zig parsePostfix; XSH xsht api summary (204 methods on 22 receivers)
- **Problem:** Implemented: field and constant-key lookup, optional and Result receivers for supported get calls, and receiver-specific methods including inferred len on Bytes. Remaining: broader registry methods, optional receiver narrowing after guarded yield, and postfix combinations reported in the frontier.
- **Recommendation:** Acceptance: no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-109 · P2 · Z2 declared types, record schemas and enums

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig; XSH docs/SPEC.md 4.7, 4.8, 4.12, 4.13
- **Problem:** Implemented: hoisted aliases, exported and module-qualified types, record constructors and defaults, generic record templates and payload-free enums. Remaining: enum backing types and payload variants, validated types and the unsupported type forms needed by closing-set files.
- **Recommendation:** Acceptance: no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table, with the unchanged positive and rejected snippets that exercise them passing through the paired runner.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-110 · P2 · Z2 Result composition, failure identity and pattern matching

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src; XSH docs/SPEC.md 4.10, 6.8, 6.10, 8.3-8.5, 8.8
- **Problem:** Implemented: ordinary and typed Results, propagation, lazy fallbacks, typed payload matching, stored failure context, retry schedules and cleanup before recovery. Remaining: nested failure patterns, additional try and match forms, secondary failures during deferred cleanup, and the pinned retry narrowing limitation (laputa-systems/xsh#52).
- **Recommendation:** Acceptance: no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table, and the cleanup-order and error-precedence witnesses pass.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-111 · P2 · Z2 effect checking, inference and parameter binding

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig; XSH docs/SPEC.md 5, 9.2, 9.6
- **Problem:** Implemented: effect lists, call-chain diagnostics, named argument order, parameter defaults and inference for supported calls and returns. Remaining: inferred signatures across additional higher-order, stream and import contexts and the parameter forms still reported in the Z2 frontier.
- **Recommendation:** Acceptance: no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table, with the unchanged effect and inference snippets passing through the paired runner.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-112 · P2 · Z2 static imports and dynamic module contracts

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src; XSH docs/SPEC.md 3.3, 4.9; src/loader.rs, src/project.rs
- **Problem:** Implemented: static import resolution, cycle rejection, module initialization and whole-program checking before effects. Dynamically loaded handles support checked contracts, named calls, defaults, value exports, callable aliases and reloads. Remaining: additional loaded signatures, argument spreads, propagation from deferred cleanup, and the module fixtures that require those forms.
- **Recommendation:** Acceptance: run the module fixtures and alias-identity witness through paired verification.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-113 · P2 · Z2 managed resource identity and cleanup order

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src; XSH docs/SPEC.md 4.11, 8.7, 10.4, 11.8; crates/xsh-registry/src/managed_resource.rs
- **Problem:** Implemented: SQLite handles share close state. Lexical defer and SQLite with scopes unwind on scope exit, returns, loop control and language failures. Remaining: additional managed resources, conditional errdefer and deferred expressions in consumers including par-map-stop.xsh.
- **Recommendation:** Acceptance: run the ownership tests and cleanup-order witness through paired verification.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-119 · P2 · zxsh does not relay SIGTERM to a running command or clean up on cancellation

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/eval.zig runCommand; XSH docs/SPEC.md 12.1-12.3
- **Problem:** runCommand waits on its child with no signal owner. SIGTERM delivered to the zxsh process alone ends it while the `run` child, in the same process group, keeps running; XSH's cancellation and exit-status rules are not implemented. Found by the standards review of 6a3f294f.
- **Recommendation:** Probe the oracle's behavior for SIGTERM and SIGINT during `run` (delivery to the process versus its group, the child's fate, the exit status), then give the evaluator one signal owner that cancels and reaps the child and exits as XSH does, with paired-runner witnesses.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-125 · P2 · Z2 stream composition, laziness and cleanup

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/{check,lower,eval,verify}.zig; XSH docs/SPEC.md streams; tests/xsh/yield-delegation.xsh
- **Problem:** Implemented: lazy named producers, delegation with child-first cleanup, collection, inferred positional producer arguments, and early close for supported aggregate and pipeline consumers. Remaining: rest and default producer arguments, streams in callable signatures, general cursor bindings, and additional pipeline compositions in the closing set.
- **Recommendation:** Acceptance: no file in apps/zxsh/compat/progress/Z2.closing.txt has a frontier label this ticket owns in the docs/roadmap.md gap owners table, with authored paired cases for definition, yield, delegation and early exit matching through the paired runner.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-135 · P2 · Z2: parameter inference increments after BPOZ-132

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/infer.zig, check.zig, lower.zig; Rust src/sema/constraints/*, guarded_requirements.rs, callable_application.rs, recursive_components.rs
- **Problem:** Private defaults support projections from imported constants, and forward pure calls resolve in declaration scope. Concrete requirements cover inferred equality and ordering, Int addition, subtraction with one concrete numeric operand, unary negation, direct UInt-return division, record field reads and simple writes, typed-map keys, display through null guards, and inferred ?? with Int or Str defaults. The unchanged compound-append and mutable-row-flow consumers pass. Typed bindings can read a guarded field after a sibling write. Specialized present, optional, and null inputs can initialize a nullable local binding or fill a fixed nullable parameter under a direct null guard on a local binding, or unconditionally. Named optional pattern bindings project inferred local payloads. Guarded record fields and list indexes handle typed Optional and Result receivers. Inferred Path and RelPath receivers preserve their type through parent and normalize. The unchanged generic-path-transforms test passes. Inferred Str and Bytes receivers support byte_at, trim and count_lines. For a bare inferred local, byte_len fixes the receiver to Str. Pure functions with fixed positional parameters specialize direct self-calls using one signature per concrete instance. Mutually recursive pure functions with fixed positional parameters infer together when operations resolve within the component. Self-recursive procs return independent Result instances and preserve nested typed Results with a declared error family. The unchanged nested mutable-capture case now passes. The recursive nested-Result case now passes with the Str failure type and equality support from BPOZ-110. A proc self-call used as a statement constrains its success type to Unit. A value-producing if-let can join an inferred branch with its concrete sibling when a function has a declared return. Mutually recursive procs with fixed positional parameters share provisional results and propagate peer effects. zxsh reports the primary effect violation at the same source call as Rust, which also emits unresolved Stream provenance diagnostics. Recursive callback effects now follow applications of mutually recursive procs with inferred effects. Other shared open requirements remain open. Binding the propagated Unit result of an already-rejected recursive call can add a redundant unsupported diagnostic. Argument conflicts spanning several functions can report in a different order than Rust and miss its secondary local-inference diagnostic. A literal null in a direct self-call can establish a nullable parameter with independently specialized payloads. The unchanged acceptance and non-null-method rejection tests pass. Nullable bounds from null expressions or peer arguments, unanchored recursive returns, and Recursive callback branches can complete with an ordinary Result. Other unresolved requirements remain open. An Int index projects the element type of an inferred List, and addition to a recursive result can constrain that element to Int or Float. Float operands also anchor inferred addition and multiplication. The unchanged recursive indexing test passes. An inferred index key and the inferred Map index domain remain open. An immutable alias of a named pure function or proc preserves separate instantiations, named and rest arguments, captures, and proc effects. Aliases can also select an export from a static import without a module contract by field, indexed constant string, or a constant-string get with propagation. Proc exports of statically imported modules now infer through direct calls and immutable aliases, with specialized effects and results. Entry-module proc exports still require parameter annotations. An inferred callback parameter used with zero or one positional argument can receive a named function in a positional call at top level or inside a proc. Closed callback targets with inferred effects contribute those effects per application and checked caller, with explicit bounds checked after effect inference. Generic pure and proc callbacks without deferred requirements other than display conversion specialize independently between applications, with one signature for repeated uses of the same parameter in an application. The unchanged monomorphic callback and statement classification tests pass. Pure statement callbacks require Unit, including inside a loop over an inferred List. Inferred len resolves List and Map. Iteration over other inferred collections remains open. Statement callbacks in Result-returning procs propagate ordinary Result[Unit] failures. An unannotated proc that checks with a Unit completion and needs no error effect supplies Result[Unit] at a callback invocation. The unchanged ground proc tail application test passes. A private proc can infer its return from a direct proc call, preserving an ordinary or typed Result and its failure domain. Private ground procs infer exact Null from literals and unannotated pure calls with literal tails. The unchanged exact Null data returns test passes, including record, list and Result shapes. An inferred proc completion can convert a displayable Err payload to ordinary Error when a success completion establishes the item type. The unchanged authored Ok and Err procedure test passes. Ordinary Result branches preserve named error identity and message. Pure branches and local bindings still reject scalar payloads for ordinary Error. The unchanged procedure completion boundary test passes. A typed Result annotation contextualizes a freshly constructed text Err that a private or statically imported proc returns as its success payload. Equality takes the missing success type from the other operand. The unchanged generic procedure Result-preservation test passes. Direct propagation from an implicit Unit proc works in expression and statement calls. Result match arms can complete with Unit. A generic match resolves its success and failure bindings from the call and reports invalid display at the argument. Mixed Unit and value completions report check.type-mismatch. The unchanged empty-completion and inferred callback-effect forwarding tests pass. Private ground procs infer a tail conditional whose branches end in literals. The unchanged omitted private proc payloads test passes. Pure calls to a stream producer report check.pure-effect at the call. The unchanged pure effect rejection and imported generic callable restrictions tests pass. error.failure creates a concrete Error value that Err can preserve. Error message and optional errno projections keep their types when a later call fixes the parameter to Error. The unchanged Error field coercion, late error kind, and Result Unit forwarding tests pass. A statement match can handle Path.read_text directly, preserving the message and available errno. The unchanged generic proc match arm exit test passes. Path.strip_prefix produces a RelPath Result, and Path.bytes and RelPath.bytes preserve raw bytes. Print accepts method expressions after a dollar name. An unresolved exported binding reports inference at its declaration before consumers check it. The unchanged generic path prefix and unresolved module export tests pass. Both unchanged Result Bool procedure condition tests pass. Direct Path.exists and Path.is_dir conditions in if and while propagate metadata failures and require the error effect. Both unchanged returning and breaking loop inference tests pass. loop and while true omit the Unit completion when their own body cannot break. break when and continue when preserve the enclosing loop target. The ? operator also propagates ordinary Result failures from an inferred callback. In an inferred proc, a callback call at the end of an ordinary if branch or body returns its ordinary Result or wraps a plain return value. Recursive calls can forward a callback unchanged in the same parameter slot. Inferred functions and unbounded procs can forward callback parameters to other inferred callables. An explicit caller effect bound rejects forwarding into a proc with inferred effects. All four unchanged full-inference-operation-boundaries tests pass. A single map stage over a nonempty list literal can complete its enclosing function with a return, preserving eager list evaluation and cleanup. An eager sort consumes a returning map over a proven nonempty source before its options and later take. Immutable List aliases and literal splices preserve source proof. A possibly empty sorted input and a direct take(0) report the relevant inference diagnostics. A count stage after a returning map yields zero on empty List input and completes the enclosing callable on nonempty input. Empty immutable local Lists can acquire an element type from later constraints in an inferred body, or report check.local-inference at the initializer when unresolved. The nonproducing-pipeline native test passes. A map block can run straight-line statements before its final expression or return. An expression produces a List and receives ordinary ignored-result checking. Effects inside a returning block still have to be permitted. The unchanged effect-permission test passes. A producing sort consumes the map before evaluating its options and supports Int, Str, Bool, and Path keys, including their resolution per generic call. All four unchanged generic-pipeline-completion cases pass with the Str Result failure type and equality support from BPOZ-110. The unchanged null-comparison case in full-inference-relational-constraints also passes. The table.print stage renders lists with a concrete record item type, including explicit columns, missing fields, width-based wrapping, and source evaluation before configuration. Table stages check inferred record or list input separately per call, with the same non-record and Any diagnostics as the reference. The native test harness uses Str.ends_with (BPOZ-108). The stage accepts a direct record producer and runs its cleanup before output. A matching zero-argument record producer can supply an inferred table proc, which consumes the cursor after evaluating options. Both unchanged generic-pipeline-table cases pass. The generic-pipeline-aggregates slice starts with Int list sum, including empty lists, checked overflow, and list or element constraints applied to inferred calls. In numeric-aggregate-regressions.xsh, recognizing sum exposes two BPOZ-125 gaps under the live and fused overflow test, a stream without an item type and calling a stream before stream execution is supported. Scalar list min and max support direct propagation, exact empty-stream failures, and per-call item constraints. The unchanged generic aggregate domain test passes. An extrema stage can project the item type of an inferred List. An all-null literal takes List[Null] in this input position. The unchanged aggregate null-item test passes. Other all-null literals still need contextual typing in checked-producer-contracts and full-inference-null-arguments. Extrema compare statically sortable record fields recursively, in field-name order. List and Result items tie, selecting the first for min and the last for max. Direct zero-argument Int streams feed sum with checked addition and cleanup. The unchanged live overflow case passes, and its fused companion still needs BPOZ-125 stream-call support. Parenthesize an aggregate pipeline before using it as a binary operand. A Result[List[Int], Str] input feeds sum directly or through an inferred parameter. Ok supplies its list and Err reports the pinned stream-stage failure. Set[Int] supplies sum directly and through an inferred parameter, accumulating each distinct value in canonical order. Direct zero-argument streams supply min and max using the same selection order and empty-stream failure as a List. A propagated aggregate result can use optional parentheses as a binary operand. Direct aggregate producers can accept fixed typed positional arguments, with written evaluation order and checked UInt conversion before the first pull. Record extrema compare fields of type Any by their runtime values. Mixed runtime kinds compare by type name, and enum tags retain their identity through Any. Inferred multi-operand list literals with Any record fields remain refused because a combined application can fail compact.indexed-build at the pin. XSH master at 4f2e72b1 reports the MinMaxItem type-domain diagnostic for that reproduction. A direct producer can infer its yielded item and fixed positional parameters per aggregate call. An inferred pure function or proc can consume a positional stream parameter once with sum, min or max and specialize separately for list and stream inputs. Ordinary Result matches can inspect an aggregate failure message through Err(error). A take limit can restrict a named producer before an aggregate or before passing it to a once-consuming inferred parameter. In generic-pipeline-aggregates.xsh, this reveals Result propagation in a try block, Err, typed Result with Unit success, error construction and match-subject support (BPOZ-110), plus the fallible producer body (BPOZ-125). Try now recovers propagated aggregate errors after cleanup and preserves an ordinary Result returned as the success value. All three unchanged generic-pipeline-aggregates.xsh cases pass. Four of the five unchanged numeric-aggregate-regressions.xsh cases match. Its remaining pipeline label is the concrete fused worker reduction (BPOZ-107). The unchanged reduce-by callback propagation test also passes. In generic-pipeline-callbacks.xsh, map can use a named pure function or proc and immutable alias chains, including defaults, rest parameters, captures, and inferred applications. List results preserve Result items. A map .field callback projects the field. The unchanged callable-aliases stream stage test passes. A List source can take a limit before or after a map. A named producer can map into a List and accept a trailing limit, including when both producer and caller specialize separately for Int and Str. The unchanged stepped, skipped and mapped_stream definitions and assertions match in the callback fixture subset. A where callback requires Bool, and flat-map appends a List per item. An adjacent map, where and terminal flat-map run in pull order. The any and all stages require Bool, short-circuit its source and close a live producer before returning. The unchanged predicate callback contract passes. The unchanged generic-pipeline-callbacks.xsh now passes, including a late callback failure that closes the stream before try returns the original string. The unchanged generic-pipeline-folds.xsh passes. A closed List or named producer supplies fold and reduce with a checked two-parameter callback and one initial value. Initial values can use positional, init:, or single-field spread syntax. Leading take bounds collection before initialization, and accumulator data may itself be a Result. The unchanged tests for explicit callback propagation and rejection of implicit Result lifting also pass. The unchanged generic-pipeline-key-domains.xsh passes. Sort accepts Int, Str, Bool, Path and records with sortable fields. Sort-by uses a field, block or named callable and retains input order on ties. Count groups Int, UInt, Str and Bool keys by their text. Standalone sort drains a live source before configuration, while sort-by configures before its first live pull. Closed private procs ending in a sort pipeline can infer their Result. The unchanged generic-pipeline-keys.xsh passes. Group-by and unique-by compare whole key values, including Str-backed Results, and preserve first-seen order. A failing key callback closes a live source before another pull. The unchanged generic-pipeline-parallel.xsh passes. One-worker par-map eagerly buffers its source, validates an explicit positive worker count, and rejects direct captured writes. Identity callbacks accept any positive worker count. The unchanged generic-pipeline-reduce-by.xsh passes. Reduce-by specializes key and value projections per application, converts Int and Bool keys, and evaluates mode and jobs options in source order before pulling. It preserves list-bearing record sums and Result-valued groups. The non-Unit statement-result rejection in statement-value-contracts.xsh also matches. Both unchanged generic-pipeline-adapters.xsh cases pass. Text lines preserve text, bytes chunks preserve Bytes, and JSON line decoders preserve typed items through checked mixed-segment json.get paths. Adapters reject placement after another structured stage. The schema gap in checked-producer-contracts.xsh remains BPOZ-109. General JSON codec calls and json.get with additional arguments remain BPOZ-108. The unchanged generic-pipeline-shapes.xsh passes with count and byte batching, fixed-seed shuffling, List, Set, Result and stream zip, and checked repeat and range. Zip drains the right side before pulling the left. The fixture uses List-valued try recovery and a direct ordinary Result proc propagation (BPOZ-110), plus Str sets (BPOZ-107). Str sets expose an existing callable mismatch in full-inference-membership.xsh (BPOZ-140) and unsupported methods in local-inference.xsh and stdlib/set.xsh (BPOZ-108). Both unchanged inferred-sort-keys.xsh tests pass. A declared List result supplies the type of a mutable empty list that feeds the tail sort, preserving nullable siblings and Any fields across appends. An implicit key block can project the current item inside its result record. The unchanged generic-pipeline-observers.xsh passes. Named, aliased and inline observers accept Unit or Result[Unit]. Tee forwards the original item and takes a live limit before the next pull. Typed callback failures close the live stream and retain the failure message and variant across try. In statement-value-contracts.xsh, the newly recognized error pattern exposes more try and typed propagation requirements under BPOZ-110 and a nested ignored-result rejection under BPOZ-140. All five unchanged generic-record-field-guards.xsh tests pass. Mixed Boolean assertions preserve evaluation order and report the failed comparison. Named guard-let bindings retain the success payload and its field proof after a diverging failure branch. Result and Optional guard failure bindings remain open under BPOZ-110. In branch-mismatch.xsh the separate-diagnostics test passes, and the other test needs scalar match (BPOZ-110). In checked-producer-contracts.xsh the typed list conditional still needs contextual list typing. A known Str operand anchors inferred string addition in either operand order. The unchanged generated alpha-name and type-shape test passes. A private proc default can infer its parameter type in declaration scope, and the default expression is checked against the proc effect clause. The unchanged generated default and cleanup test passes. The unchanged generated named-argument and cleanup test passes. Exported streams now reach direct collect through static imports (BPOZ-125). All four unchanged full-inference-generated.xsh tests pass. cli.parse with empty argv accepts closed scalar default descriptors, including named constant schemas. An Int operand anchors inferred multiplication in either order. In rank1-inference.xsh the generated type-shape case now passes, which exposes inferred addition and multiplication where both operands are unbound. The default-parameters.xsh test bodies expose propagation, named spread and method requirements alongside a separate effect diagnostic (BPOZ-140). In full-inference-pattern-guards.xsh the newly observed refusal is an empty list without a declared type, alongside a callable-mismatch diagnostic divergence (BPOZ-140). In full-inference-procedures.xsh a Result-returning inferred callback is now refused explicitly under BPOZ-135. All four unchanged full-inference-projected-fallback.xsh tests pass. A null guard on the same immutable argument field can satisfy an inferred Str field projection without narrowing sibling fields. A field used with byte_len fixes the projected type to Str. The direct field condition also unblocks all three record-field-arithmetic.xsh tests and exposes additional inferred spreads, stores and operators in full-inference-equality.xsh and full-inference-pattern-guards.xsh. Other aggregate item and source shapes remain open. User-defined failure types in callbacks, forwarding through an explicitly bounded callee, generic targets with deferred operations other than display, callable storage and module lookup by runtime key remain open. Other guarded payload uses, compound inferred field writes, arithmetic and storage, remaining proc parameter forms, and methods remain open. The pinned Rust compiler reports compact.indexed-build for an unanchored null default (https://github.com/laputa-systems/xsh/issues/34) and panics when a default calls an inferred identity function (https://github.com/laputa-systems/xsh/issues/35). The pin also reports compact.indexed-build with “guard local payload disagrees with its actual source” when a non-null guard on an inferred UInt? field is followed by a read into an Int binding (https://github.com/laputa-systems/xsh/issues/38). Initializing a named UInt? local with an inferred value fails compact.indexed-build in pinned Rust XSH for Int, UInt and null inputs (https://github.com/laputa-systems/xsh/issues/39). The pinned Rust compiler reports compact.indexed-build when a generic Path transform or trim result is passed to another inferred call, even through a local binding (https://github.com/laputa-systems/xsh/issues/40). All three unchanged full-inference-uint-arithmetic.xsh tests pass. Anchored division and remainder preserve intrinsic types through aliases. UInt values are checked at their eventual storage or return boundary, and equality compares matching record fields across Int and UInt. The unchanged repeated optional guards test in full-inference-order.xsh passes. A value-producing if let checks a typed optional binding at specialization, including exact null calls and repeated guards on the same input. The unchanged guarded value-flow and annotated-local tests in full-inference-order.xsh pass. Null guards with the value on the left check typed optional results per call and can specialize an unannotated optional initializer to exact Null. The pinned Rust compiler rejects the equivalent guard with null on the left at compact.indexed-build because the guard comparison does not test its actual source for null (https://github.com/laputa-systems/xsh/issues/43). Both unchanged full-inference-null-arguments tests pass. An all-null list has its exact List[Null] domain. A typed optional-item list destination contextualizes fresh positional literals through inferred calls and supplies branch types for conditional literals and comprehensions. The pinned Rust compiler rejects the equivalent named contextual argument at compact.indexed-build with generic type binder disagrees with the checked argument (https://github.com/laputa-systems/xsh/issues/44). All three unchanged full-inference-deferred-fallback tests pass. Text parse results can be stored and forwarded, UInt-returning inferred fallbacks handle wrapped Int and UInt payloads with the existing checked return, and byte slices respect UTF-8 boundaries. The unchanged generic value proc test in full-inference-procedures now returns from a value-producing if-let branch and exits from the other. All nine unchanged full-inference-relational-constraints tests pass. Inferred fallbacks handle typed Result sources, and a fresh Ok fallback keeps the error family of an inner Result selected from an Optional or Result wrapper. The unchanged copied-record storage test without an optional consumer passes. An independent record literal immediately replacing a copied local establishes its storage per call, using a nullable record for an exact Null input and preserving the original argument. The unchanged copied-storage test that waits for all call arguments passes. An immediate replacement from a second parameter works after positional or named arguments bind and through forwarding. A null input also respects a declared nullable record bound already checked against the original argument. The unchanged multiple-replacement bounds test passes. Straight-line replacements of one copied local choose a shared record layout, and incompatible replacements are rejected at the call. The unchanged signed-witness and checked unsigned storage tests pass. Copied numeric locals pick a signed type for mixed writes from null unless an unconditional nullable UInt parameter requires UInt. Checked writes and taken fallbacks retain the pinned unsigned diagnostics. The unchanged compatible record upper-bound test passes. A nullable parameter can bind copied null storage to a narrower record type. The runtime retains wider fields for equality and reduction. Three unchanged guarded storage tests pass. A matched value-producing presence pattern or direct non-null comparison can copy and replace a local. Exact Null guards skip the requirement, and immutable bindings retain exact Null. Unannotated conditional expressions join a scalar and Null in either branch order. The unchanged optional branch-order test in local-inference.xsh passes. The unchanged nullable-bound ordering and forwarded-storage tests pass. Independent immutable initializers can appear before a copied replacement, and a conflicting record field is diagnosed at the call. An and assertion can track the failed comparison and skipped operands along a conjunction chain. All 22 unchanged full-inference-order.xsh tests pass. Compatible copied lists, maps, sets, and nullable records preserve their types. Shared positional arguments contextualize empty lists and exact Null, and cyclic copied parameters choose their common type from the inputs and dependent writes. Contextual Set[UInt] construction checks negative elements, and membership compares signed and unsigned integers. Other record width changes, conditional stores to existing mutable bindings, and named cyclic calls remain open. The unchanged fresh Result success-domain test passes. Fixed Results preserve both domains, and a fresh text Err takes its success type from the replacement across direct, named, nested and forwarded calls. The unbound case reports check.local-inference. Both unchanged full-inference-result-storage.xsh tests pass. Fieldless error variants construct and compare normally. Fresh Ok values take the replacement failure domain in direct, named, nested and forwarded copied calls. A pair of fresh Ok values retains ordinary Error when no argument establishes a failure type. Typed List.push also constrains the type of a captured item and constructs a new list. The unchanged mutable-capture and ground record-element tests pass. A generic map lookup can use the key type constrained later by the body, and bytes.concat keeps the original bytes and order. The unchanged late map-key, forwarded map-read and byte-concatenation tests pass. The unchanged map-method and loop-transfer fallback cases now pass. A statement callback propagates its specialized failure type through an inferred proc, including widening to Error when an assertion or Ok tail establishes that result. The unchanged statement callback failure test passes. An explicit Result[Int] wrapper remains refused. Both XSH at the pin and default-branch revision 48e029ac8 accept the Error.message access and then fail at runtime with missing-field: message (https://github.com/laputa-systems/xsh/issues/46). All six tests in full-inference-index-conversion.xsh now match. Contextual NonEmpty literals supply inferred List parameters, sliced lists retain their item type, and conversion to Path accepts either text or raw bytes. Unsafe conversions and incompatible item or receiver domains are rejected at the pinned locations. All ten implicit-result-return tests pass, including mixed Result tails, indexed propagation and ordered two-worker callbacks. Widening a nominal failure to Error preserves its identity, message and errno. A mutable NonEmpty binding supplied to a generic call is still refused. The Rust verifier also rejects an ordinary mutable Int passed to identity at the pin and at e2307d9ac (https://github.com/laputa-systems/xsh/issues/47). All seven unchanged full-inference-conversions.xsh cases pass. The seven full-inference-error-projections.xsh and six value-pipeline-holes.xsh tests also match. Generic empty arguments can acquire a type through later uses, including record projections. An unresolved argument retains its original diagnostic location. The seven unchanged par-map-result tests match, including worker returns, propagation and error traces through the calling function. Bytes as Str validates UTF-8, preserves the first invalid byte offset through recovery, and carries its error effect. Inferred slice conversions constrain the receiver to Bytes, including a guarded field whose underlying storage remains optional. Pinned XSH and master at `585d6320` reject a contextual named empty list in a generic identity call with missing binder evidence, while a positional empty list succeeds (https://github.com/laputa-systems/xsh/issues/49). The same revisions reject passing `map.empty()` directly to a generic identity call with a declared Map destination. Binding the map to a typed local first succeeds (https://github.com/laputa-systems/xsh/issues/50). All five binding-defects cases and all five narrowing-loop-back-edges cases match. Compound record stores and effectful calls invalidate loop narrowings where required. Returned map branches use the declared key and value types across a context block. All four compact-declarations and four diagnostic-rendering cases also match. All four item-shorthand tests and both branch-mismatch tests match, including callback item binding and scalar match branches. Both full-inference-collect-expressions tests match. A call with an inferred yield operand checks the item storage or delegated list requirement. All 13 error-context-blocks tests match. Contextual messages preserve the nominal payload and follow cleanup in suspended stream producers. Empty-list membership preserves left-operand evaluation. Equality and inequality assertions and failures propagated by called procedures retain their nominal error in a try capture. The native suite gains seven pinned cases across five files. Both inferred-stream-reassignment cases and both typed-set-producers cases match the pin. Mutable empty set element inference through a later update remains unsupported.
- **Recommendation:** Work these as slices in order; each lands with all checks green and drops named refusals as it goes. (2) Order independence: check a function on demand at its first forward reference, in its declaration's scope, and refuse a body that reads a global not yet checked (full-inference-order, operation-boundaries). (3) Procs with the Result[T, Error] envelope and a finite effect contract, and defaulted parameters without a type, check.infer-param (full-inference-deferred-effects, generic-proc-bare-returns). (4) The requirement framework, solved after the body: equality, Display conversion, arithmetic, ordering, negation and store-value first, with codes as Rust check/args.rs:349-388 and operator choice in the instance overlay (full-inference-uint-arithmetic, full-inference-result-storage, full-inference-equality). (5) Row variables and field requirements (full-inference-equality, inferred-compound-list-append, full-inference-row-flow). (6) Known-arguments, non-null guards (guarded_requirements.rs:84,349), the ?? fallback, optional chaining and nullable storage bounds (full-inference-order, deferred-fallback, projected-fallback, guarded-row-null-input). (7) Method families and single-receiver anchoring (generic-path-transforms, operation-boundaries test 1). (8) Recursive components (decl.rs:1225-1279), callbacks, generic functions as values, and iteration (null-arguments, operation-boundaries tests 3 and 4, generic-pipeline-*). The order follows from the frontier rows for these files. Re-pick each slice's consumer by the closing-set rule when it starts.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-156 · P2 · macOS Path.read_text hangs after a FIFO writer closes

- **Area:** zxsh filesystem I/O
- **Where:** apps/zxsh/src/eval.zig path_read_text and vendor/zio/src/io.zig fileReadStreamingImpl
- **Problem:** On macOS arm64 at bed4c30b, create a fresh FIFO named input and run a script containing let text = p"input".read_text()? followed by print $text. From a second process open input for writing, write the six bytes sample, and close it. XSH at 3b22d0a44 prints sample and exits 0. zxsh remains blocked past a two-second watchdog. A process sample shows the evaluator waiting in fileReadStreamingImpl and kqueue.poll. This also prevents a native test from completing normally when its FIFO writer closes.
- **Recommendation:** Trace data and EOF delivery for the named FIFO in the streaming reader. Add a bounded macOS regression that checks the bytes and normal process exit after the writer closes, and retains the no-writer timeout test.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-161 · P2 · Optional generic field accepted in string interpolation that Rust rejects

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig display checks for interpolated optional values; generic record instantiation
- **Problem:** `type Box[T] = {value: T?}` then `let a: Box[Int?] = {value: null}` then `print ${a.value ?? 4}`: Rust XSH 389b6ab57 rejects with check.display-conversion, zxsh accepts and prints 4. Found by the generic constructor lane; it probably predates that lane.
- **Recommendation:** Make the display check see the declared field type T? substituted with Int? (a nested optional) the way Rust does, add the program as a paired parity case, and confirm the native ratchet holds.
- **Fix with:** root-cause
- **Effort:** S

### BPOZ-165 · P2 · Filesystem failures under `?` stay fatal in procs that return Result

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/eval.zig path_mkdir and path_read_text/read_bytes/read_lines (propagate without a Result destination); apps/zxsh/src/lower.zig the fused `?` lowering for path builtins
- **Problem:** `proc g(root: Path) [fs, error] -> Result[Unit] { fp"/dev/null/x".mkdir()?\n Ok() }` then `assert g(p".") is Err(_)` passes in Rust XSH 389b6ab57; zxsh exits 3 with `err: fs-mkdir: NotDir`. The same happens for `let text = fp"{root}/absent.txt".read_text()?` (`err: fs-read: FileNotFound`). mkdir propagates unconditionally and the fused read only wraps when its destination slot is a Result, so the enclosing proc's Result return never receives the failure.
- **Recommendation:** Lower these builtins under `?` to produce a Result and route it through result_propagate, so the frame's returnsResult decides between Err and failure like other propagation sites; add both programs as paired cases.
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
- **Where:** build.zig:279-297; docs/consumer-export.md
- **Problem:** The docs step registers stdx, aho-corasick, bencode and http with https://example.invalid source URLs and the rev label integration. It does not document the other exported packages (docs/consumer-export.md counts 48) or point at their real source locations.
- **Recommendation:** Register the exported packages with stable repository URLs and rev labels, update the measured acquisition figures after the export correctness work, and keep docs/consumer-export.md aligned with the generated set.
- **Fix with:** none
- **Effort:** M

### BPOZ-106 · P3 · libs/sys lacks XSH's partition writers, block-device discovery and supervisor loop

- **Area:** XSH campaign Z6
- **Where:** libs/sys/README.md (Differences from XSH); libs/sys/src
- **Problem:** Device storage commands carry wire layouts and validation but no partition writers, fake-fixture replay or block-device discovery, and the Landlock/PID1 helpers do not fork, exec or own the supervisor's wait loop.
- **Recommendation:** Implement the operations the zxsh target's Linux scenarios call, cross-compiled and fixture-tested from macOS, and close runtime evidence on a real Linux host with the named capability.
- **Fix with:** reference-parity
- **Effort:** L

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

### BPOZ-158 · P3 · par-map with several failing items reports a different item than Rust usually does

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig (par-map recovery inside try); apps/zxsh/src/eval.zig (par-map worker stop); XSH docs/SPEC.md par-map failure selection
- **Problem:** On `[1, 2, 3] |> par-map(jobs: 2)` inside `try` where items 2 and 3 fail, Rust reported item 2 in 198 of 200 runs and zxsh reported item 3 in 43 of 50 runs (independent review of 29f27379). XSH's SPEC allows either because an item stopped before it fails never reports, so this is not a spec violation, but any paired case with two failing items will be flaky. Current parity cases cover one failing item.
- **Recommendation:** Decide whether parity should match Rust's usual lowest-index outcome; if so, make zxsh select deterministically within the SPEC without starting new items after the stop, and add a multi-failure paired case run repeatedly.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-159 · P3 · Verifier admits result_ok of a Stream inside try without a cleanup-base check

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/verify.zig result_ok Stream rule (requires only a proc); apps/zxsh/src/eval.zig promoteStreamCleanup and try cleanup_base
- **Problem:** Unproven. promoteStreamCleanup moves a stream's cleanup to the frame base, shifting entries under a try block's saved absolute cleanup_base. Hand-written IR with result_ok(stream) inside a try could make recovery run an outer cleanup early. The checker only emits Ok(stream) in return or tail position, so source programs cannot reach it, but the verifier is meant to reject malformed IR on its own.
- **Recommendation:** Write a hand-IR verifier test with result_ok(stream) inside a try; if it verifies and misorders cleanup, restrict the rule to return or tail position.
- **Fix with:** none
- **Effort:** S

### BPOZ-163 · P3 · Confirm and file suspected Rust XSH defects found during Z2 lanes

- **Area:** XSH campaign Z2
- **Where:** laputa-systems/xsh at the default-branch tip (oracle pin 389b6ab57)
- **Problem:** Unconfirmed at the XSH tip and unfiled. (1) `let opts = cli.applet(["-a", "x", "-b"], {a: {form: "-a V", repeated: true}, b: {form: "-b", default: false, conflicts: "a"}})?` then `let values: List[Str] = opts.a` exits 3 with `expected List[Str], found Null`. (2) `type Box[T] = {value: T}`, `const n = 3`, `const a = Box(value: n)` is rejected with check.const. (3) Less certain: `type Marker[T] = {name: Str}` with `proc f(m: Marker[Int] = Marker(name: "d"))` is rejected with check.constructor-inference. (4) Printing an Any value reports check.dynamic-boundary in Rust where zxsh reports check.display-conversion; decide which is intended.
- **Recommendation:** Reproduce each at the XSH default-branch tip; file the ones that still fail in laputa-systems/xsh with the bug-report skill and record the issue numbers in the roadmap.
- **Fix with:** bug-report
- **Effort:** S

### BPOZ-164 · P3 · Value block under a list annotation is checked without the annotation context

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig let-binding early context (context_value) for value blocks
- **Problem:** `let braced: List[Int?] = { [86549, null] }` reports check.type-mismatch (expected Int, found Null; expected List[Int?], found List[Int]); Rust XSH 389b6ab57 accepts it. Present on main before the match lane merge; that merge unmasked it in tests/xsh/ground-producer-contracts.xsh test_checked_list_storage_accepts_conditional_arms_with_null_and_empty_lists.
- **Recommendation:** Pass the binding annotation into the value block tail the way list literals receive it, add the program as a paired parity case, and confirm the native ratchet holds.
- **Fix with:** root-cause
- **Effort:** S

### BPOZ-166 · P3 · Err propagated through a closed callable loses its origin and call path

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/eval.zig propagatedFailure and result_propagate call frames for closed_call targets
- **Problem:** With `proc inner() [error] -> Result[Unit] { error.fail("boom") }`, a `proc propagating(root: Path) [fs, error] -> Result[Unit] { inner()?; Ok() }` stored in a `Builder` record field and called through `run_step(...)?` at top level: Rust XSH 389b6ab57 reports `at` inner's body (2:3-3:1) with call path run_step, propagating, inner; zxsh reports `at` the `?` in propagating (5:3-5:11) with only `proc propagating` in the call path. Structural parity compares both, so any test that lets such a failure escape differs.
- **Recommendation:** Keep the original failure origin and append each Result-returning frame as the Err crosses a closed_call boundary, matching the direct-call path; add the program as a paired case.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-167 · P3 · Early-fix refusals rewrite every type mismatch in the function body

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/check.zig refuseMismatchesAfterEarlyFixes and noteEarlyFix
- **Problem:** After a `??` default or an integer accumulator fixes an inferred local early, refuseMismatchesAfterEarlyFixes rewrites every check.type-mismatch whose span lies in that function body into zxsh.unsupported, dropping its label and secondary. A genuine mismatch unrelated to the early fix in the same body, which Rust also reports as check.type-mismatch, becomes a refusal, so a negative test expecting `[check.` cannot pass there. The ratchet lost nothing when this landed (b539c538), but the rewrite is wider than the false rejections it targets.
- **Recommendation:** Emit the refusal where the disagreement with the early-fixed type is detected (the store or annotation check that sees the fixed variable), and delete the after-the-fact rewrite; keep the four refusal inputs in tests.zig.
- **Fix with:** root-cause
- **Effort:** M


Prefix: BPOZ
Next: 125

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
- **Problem:** Implemented: use/export, resolution beside the importer, through XSH_MODULE_PATH and the entry's project roots, doc-comment and top-level rules, cycle rejection, one program checked before effects, module initialization order, multi-file diagnostics and call paths. Remaining: `export use`, module-qualified types and error families (`alias.Type`, alias identity of types and errors), `module.load`, and the native tests' support modules, which need features beyond modules.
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

### BPOZ-117 · P2 · Z2.4: zxsh lacks statement Result calls, named arguments, target-typed variants and fail

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src; XSH docs/SPEC.md 5.5, 6.3, 8.1, 8.3, 8.8
- **Problem:** A Result outside ? is refused, so db.begin(mode: .Immediate) and db.commit() as statements, named arguments, `.Variant` read against an expected enum and `fail` cannot be expressed. Reference limit (matched, per docs/roadmap.md): at abfcce22, in `proc go() [io] -> Result[Unit]` whose tail is a call to `pure step() -> Result[Unit] { fail "broken" }`, the bare tail `step()` propagates (stderr `err: validation: broken`, exit 3), while `step()?` is refused with `check.effect-violation: \`?\` requires the \`error\` effect` (exit 2). docs/SPEC.md:3139 and :3226 call `?` in statement position redundant, and tests/xsh/statement-propagation.xsh:271 says both forms propagate from a Result[Unit] tail; zxsh matches the observed behavior.
- **Recommendation:** Represent Result values in the IR and verifier, propagate statement-position Results, and add named arguments, target-typed enum variants and fail, with XSH's diagnostics. Accept when (1) no file in apps/zxsh/compat/progress/Z2.closing.txt has the frontier label `target-typed variants` or `named arguments to this method`, except files that also need another ticket's construct, listed with that label and owner; (2) authored paired cases under apps/zxsh/parity/cases/ cover a statement-position Result call that succeeds and one that fails, named arguments in order and out of order with a wrong-name diagnostic, a `.Variant` against an expected enum, and `fail` at top level and inside a proc, all matching through the paired runner; (3) the checks in docs/roadmap.md "Checks for a zxsh change" pass with the progress ratchet updated.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-118 · P2 · Z2.5: zxsh cannot run examples/sqlite-settings.xsh: no with scopes or sqlite module

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src; libs/sqlite; XSH examples/sqlite-settings.xsh, docs/SPEC.md 4.11, 10.4, 15 SQLite
- **Problem:** The practical SQLite consumer needs a managed SqliteDb with `with` scope release, transactions, execute and query results, and its errors, through the zxsh adapter that BPOZ-104 specifies.
- **Recommendation:** Add managed resources whose aliases share identity and close state, with XSH's cleanup order, and the part of the BPOZ-104 adapter over libs/sqlite the example uses, with transaction, result, alias and cleanup tests. Accept when the unchanged example matches Rust through the paired runner, database file included. This includes what BPOZ-115 left for SQLite cells: optional unions over the cell type Union[Int, Float, Str, Bytes]? with the key != null and key is Str narrowing the example uses, row["key"] record indexing, and Bytes cell values, each probed against Rust XSH first (its compact runtime refuses some user-declared optional unions with compact.indexed-build; match that).
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-119 · P2 · zxsh does not relay SIGTERM to a running command or clean up on cancellation

- **Area:** XSH campaign Z3
- **Where:** apps/zxsh/src/eval.zig runCommand; XSH docs/SPEC.md 12.1-12.3
- **Problem:** runCommand waits on its child with no signal owner. SIGTERM delivered to the zxsh process alone ends it while the `run` child, in the same process group, keeps running; XSH's cancellation and exit-status rules are not implemented. Found by the standards review of 6a3f294f.
- **Recommendation:** Probe the oracle's behavior for SIGTERM and SIGINT during `run` (delivery to the process versus its group, the child's fate, the exit status), then give the evaluator one signal owner that cancels and reaps the child and exits as XSH does, with paired-runner witnesses.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-121 · P2 · Z2: zxsh refuses float, suffixed number, triple f-string, regex and @ literal forms

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/lexer.zig, parser.zig; XSH docs/SPEC.md literals
- **Problem:** zxsh refuses `1.5`, number literals with a unit suffix (`5ms`, `10s`), `f"""..."""`, `rx"..."` and `@` expressions. Each refusal is a frontier label owned by this ticket in docs/roadmap.md "Z2 gap owners"; they block Z2 closing-set files.
- **Recommendation:** Add each literal form with XSH's value and type: Float, durations and sizes as XSH defines them, triple-quoted f-strings, regex literals as values the regex module can consume later. Probe each against Rust XSH at the target first. Accept when no Z2 closing-set file has a frontier label this ticket owns, with the unchanged snippets that exercise them passing through the paired runner. Float values (arithmetic, comparison, display and equality as XSH defines them) come with the float literal; BPOZ-115 left them here.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-122 · P2 · Z2: zxsh rejects syntax Rust XSH accepts with parse errors instead of naming it unsupported

- **Area:** XSH campaign Z2
- **Where:** apps/zxsh/src/parser.zig, check.zig; apps/zxsh/compat/progress/frontier.tsv
- **Problem:** In the Z2 closing set, `ERR parse.expected-expression`, `ERR parse.expected-terminator` and `ERR parse.expected-token` appear on files Rust XSH runs. zxsh does not recognize the construct, so it reports a syntax error instead of a named `zxsh.unsupported` refusal. The frontier then counts parse noise, not missing features, and the construct has no owning ticket.
- **Recommendation:** For each `ERR parse.*` or `ERR check.*` label on a Z2 closing-set file, find the construct in the source, and either implement it under the ticket that owns it or make the parser or checker refuse it as `zxsh.unsupported` with a label naming the construct, added to the gap owners table in docs/roadmap.md. Accept when no Z2 closing-set file has an `ERR` label in frontier.tsv.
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
- **Problem:** `cli main(...)` single entries parse options, help and usage errors (BPOZ-116), but a `cli` block declaring subcommands is refused with the frontier label `cli subcommands`. No Z2 closing-set file carries that label at abfcce22.
- **Recommendation:** Add cli subcommand declarations, dispatch, per-subcommand help and usage errors as the reference does. Accept with tests/xsh/signature-cli-subcommands.xsh's cli forms through authored paired cases, and when no closing-set file has the `cli subcommands` label.
- **Fix with:** reference-parity
- **Effort:** M


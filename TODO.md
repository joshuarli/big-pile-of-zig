Prefix: BPOZ
Next: 21

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.
### BPOZ-1 · P1 · Exported packages drop production build behavior, so tf cannot consume fastmem or multi-module packages

- **Area:** Consumer exports
- **Where:** scripts/export.py:10-45,85-122; libs/fastmem/build.zig:58-170,213-251; libs/tracy/build.zig:98-142; libs/tls/build.zig:69-148; libs/quic/build.zig:16-84; scripts/consumer-check.sh:13-74
- **Problem:** The exporter writes a uniform wrapper around src/root.zig from regex-inferred dependencies and module names. It omits fastmem_options and the target-specific dispatch objects, tracy_options and the vendored C client, tls build_options and its crypto wiring and extra modules, and exports only quic instead of quic, quic-tls and quic-io. Dependency paths resolve against the process cwd at scripts/export.py:25 instead of the manifest parent. Unproven in this session beyond source reading and the review's isolated reproduction: no external fastmem operation has been built or run.
- **Recommendation:** Share each package's real production build logic between the development checkout and exported consumption: copy the actual build inputs and rewrite only the local dependency paths. Preserve module names, source roots, options, resources, foreign sources, linkage and feature propagation. Acceptance: an external consumer outside the development checkout imports and exercises fastmem on macOS arm64, cross-compiles for Linux x86_64, consumes quic-io, and builds configurable tracy and tls modules, with the original target and dispatch settings visible in the exported build.
- **Fix with:** architect
- **Effort:** L
- **Design:** docs/rfc/BPOZ-1-consumer-export-build-semantics.md

### BPOZ-2 · P1 · Module-filtered and fuzz selections can succeed while attaching no tests

- **Area:** Build graph and verification
- **Where:** build.zig:67-99,210-216; build/catalog.zig:34-50; tools/ziglint/build.zig:1-68; scripts/verify.sh:1-11
- **Problem:** Cross-module tests are registered only when module_filter is null, so `./zig build test-component -Dmodule=http` exits zero with no component test attached. Missing bench and fuzz steps are silently ignored by `if (depStep(...))`, so `./zig build fuzz -Dmodule=ziglint` has no work although the catalog advertises fuzz for ziglint. verify.sh only checks exit status. Proven by source reading.
- **Recommendation:** Fail, or return a distinct unsupported result, when an explicitly requested step has no compatible work. Require every advertised bench and fuzz capability to have a registered step. Make supported lanes report the jobs and tests they executed, and add a regression asserting that an unsupported selection fails.
- **Fix with:** test-audit
- **Effort:** M

### BPOZ-3 · P1 · Root lint filters parse errors and stops analyzing the malformed file

- **Area:** Lint gate
- **Where:** build.zig:104-117; tools/ziglint/src/Linter.zig:169-170; tools/ziglint/src/main.zig:526-543; tools/ziglint/src/rules.zig:10
- **Problem:** Z003, the parse-error rule, is absent from the root --only list. Linter.lint returns after a parse failure and writeDiagnostics drops diagnostics whose rule is disabled, so a malformed source file that no compiled root references can be scanned with no active finding. Proven by source reading.
- **Recommendation:** Report parse and source-loading failures unconditionally regardless of the enabled style rules. Add a malformed-file regression to scripts/lint-proof.sh and keep it passing after a restore. Track named-package resolution separately from this gate.
- **Fix with:** test-audit
- **Effort:** S

### BPOZ-4 · P2 · Exported package fingerprints change on every export

- **Area:** Consumer exports
- **Where:** scripts/export.py:109-116; docs/consumer-export.md:17-22
- **Problem:** The low 32 bits of each package fingerprint come from os.urandom, so repeating an export on unchanged input gives every package a different identity. The review reproduced this; source reading confirms it.
- **Recommendation:** Derive the low bits deterministically from the source manifest fingerprint while keeping Zig's name CRC32 contract. Add a repeat-export byte comparison to export-check so unstable output fails.
- **Fix with:** single-source-of-truth
- **Effort:** S

### BPOZ-5 · P2 · External consumer proof runs inside the development checkout with its compiler

- **Area:** Consumer exports and verification
- **Where:** scripts/consumer-check.sh:1-94; build.zig:46-55
- **Problem:** The consumer is created under the original repository's .work and invokes the original repository's launcher. The four selected packages also avoid fastmem options, generated option modules, configurable backends and multi-module packages. The small measured payload proves that closure only, not that the 24 generated packages are usable.
- **Recommendation:** Build the consumer from a committed-tree snapshot outside the development graph, using a compiler path owned by the consumer, and cover the fastmem, multi-module and configurable cases. Keep the acquisition checks that reject escapes and compiler payloads.
- **Fix with:** isolate-effects
- **Effort:** M

### BPOZ-6 · P2 · Offline gate still exercises only a small workflow subset

- **Area:** Verification
- **Where:** scripts/offline-check.sh:60-90; docs/commands.md
- **Problem:** The gate now builds from the committed Git tree, denies non-loopback egress with sandbox-exec, uses independent caches and makes the original checkout unreadable in the relocated run. It still runs only the compiler version, static check, stdx unit tests, component tests and graph reporting, so other declared offline workflows remain untested in that environment.
- **Recommendation:** Enumerate the declared offline workflows, run each in the sandboxed committed-tree checkout, and keep the sentinel, fresh-cache and relocation checks. Report which workflows ran and which were unavailable.
- **Fix with:** none
- **Effort:** M

### BPOZ-7 · P2 · Extracted compiler payload is trusted after the archive hash check

- **Area:** Toolchain integrity
- **Where:** zig:75-84,137-163; scripts/offline-check.sh:94-111
- **Problem:** The launcher hashes the archive once, then trusts the extracted zig executable and stdlib using existence checks and a marker it writes itself. A modification to the extracted payload after extraction is not detected. Unproven exploitation; source verified.
- **Recommendation:** Verify a fresh extraction against the archive, for example by hashing the extracted payload or re-extracting into a temporary directory and comparing. Add a corruption case that alters the extracted binary or stdlib and expects rejection.
- **Fix with:** security
- **Effort:** M

### BPOZ-8 · P2 · verify does not produce commit-bound structured evidence

- **Area:** Evidence
- **Where:** scripts/verify.sh:1-11; docs/testing.md:41-49
- **Problem:** docs/testing.md says verify reports a current aggregate of executed tests, but the driver only loops over lanes and checks exit codes. No per-lane job or test count, host, target, backend, compiler, status or log location is recorded, so broad completion claims cannot be checked.
- **Recommendation:** Have verify write a small structured result record bound to git HEAD containing the executable or job, host, target, backend, compiler, executed count, status and artifact or log location. Update docs/testing.md to describe the record and remove the unsupported aggregate claim.
- **Fix with:** none
- **Effort:** S

### BPOZ-9 · P2 · ziglint cannot resolve named package imports

- **Area:** Lint gate
- **Where:** tools/ziglint/src/ModuleGraph.zig:202-232; build.zig:110-117
- **Problem:** ModuleGraph resolves std and relative source imports, then returns null for ordinary named-package imports. Putting all packages in one checkout has not given the linter the cross-package context the campaign wanted. The effect on findings is unproven; the missing resolution is source verified.
- **Recommendation:** Feed named-module mappings from the build graph into ModuleGraph and add a cross-package regression that resolves an import of one exported module from another.
- **Fix with:** architect
- **Effort:** M

### BPOZ-10 · P2 · Inherited HTTP protocol tests are not classified in the test pyramid

- **Area:** Test pyramid
- **Where:** libs/http/build.zig:126; tests/e2e.zig:1-24; docs/testing.md:3-13
- **Problem:** tests/e2e.zig only references types from seven modules and performs no operation through four of them. The real TLS and HTTP/3-QUIC integration paths live in the HTTP build and are reached through test-unit aggregation. The claimed seven-module pipeline is compilation coverage, not a behavioral workflow.
- **Recommendation:** Classify and expose the inherited protocol tests as integration and end-to-end lanes before adding more test scaffolding, and correct the tier descriptions in docs/testing.md.
- **Fix with:** test-audit
- **Effort:** M

### BPOZ-11 · P2 · Default crypto selection is host-dependent with no pinned production backend

- **Area:** Crypto and CI
- **Where:** build.zig:5,18; libs/tls/build.zig:48-54,85-121; docs/architecture.md
- **Problem:** The root defaults to crypto=.auto and TLS's non-native path resolves, links and translates headers for the host's libcrypto. The recorded macOS results used host OpenSSL. Native crypto is a development backend with no production validation, and no pinned libcrypto backend is vendored.
- **Recommendation:** Make backend selection deterministic at the root, then finish one pinned production backend, OpenSSL or AWS-LC, with its build inputs vendored and its selection recorded in the results file.
- **Fix with:** architect
- **Effort:** L

### BPOZ-12 · P2 · Native gates ran only on macOS arm64

- **Area:** Crypto and CI
- **Where:** docs/architecture.md host matrix; TODO.md (previous open work)
- **Problem:** Linux x86_64 and Linux aarch64 compiler archives are pinned and sha256-verified but never executed natively. Linux-specific gates, including fastmem dispatch and io_uring, have no recorded execution.
- **Recommendation:** Run the native gates on Linux x86_64 and Linux aarch64 hosts and record the results in the structured evidence file with host, target, backend and compiler.
- **Fix with:** none
- **Effort:** L

### BPOZ-13 · P2 · Toolchain minisign signatures have never been verified

- **Area:** Toolchain integrity
- **Where:** zig:68-73; toolchain/zig.minisign.pub; docs/toolchain.md; TODO.md (previous open work)
- **Problem:** The launcher verifies signatures only when minisign is installed. The public key and detached signatures are committed, but minisign was absent on the host used for the recorded run, so the signature path is unexercised.
- **Recommendation:** Run the launcher with minisign present for each bundled archive and record the outcome in docs/toolchain.md and the structured results file.
- **Fix with:** none
- **Effort:** S

### BPOZ-14 · P2 · The repository has no active root CI workflow

- **Area:** Crypto and CI
- **Where:** .github/workflows (no active root workflow in commit 1f48184); docs/architecture.md
- **Problem:** Imported workflows under library directories do not provide repository-level CI. A passing local run is not checked on a clean Linux host, and no lane result is bound to a push.
- **Recommendation:** Add a root workflow that runs the committed-tree offline gate and, once Linux hosts are available, the native lanes, recording the structured results file as an artifact. This is filed for a later owner-directed change; no workflow was edited in the current pass.
- **Fix with:** none
- **Effort:** M

### BPOZ-15 · P3 · Archive-based consumer route with URL and hash is unverified

- **Area:** Consumer exports
- **Where:** docs/consumer-export.md:39-44; TODO.md (previous open work)
- **Problem:** Exports use relative path dependencies, which suits a vendored consumer of a private development repository. Fetching immutable archives with URL plus hash needs a public artifact host and has not been exercised.
- **Recommendation:** Once a public artifact host exists, publish one exported package, fetch it by URL and hash from a separate consumer, and document the route in docs/consumer-export.md.
- **Fix with:** none
- **Effort:** M

### BPOZ-16 · P3 · Cross-branch module and type identity from archive artifacts is unproven

- **Area:** Consumer exports
- **Where:** scripts/consumer-check.sh:17-74; docs/consumer-export.md:42-44; TODO.md (previous open work)
- **Problem:** The vendored diamond compiles with one stdx copy and both branches, but it does not prove that consumers of separate archives resolve one shared dependency type.
- **Recommendation:** Add an archive-based diamond consumer that exercises a value of a shared type across both branches and assert that the dependency resolves to one package.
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

### BPOZ-19 · P3 · Fuzz evidence does not distinguish corpus replay from mutation fuzzing

- **Area:** Evidence
- **Where:** docs/commands.md; build/catalog.zig:24,34-45
- **Problem:** The recorded HTTP fuzz command supplies no mutation budget. A successful replay-capable invocation is reported as fuzz evidence even though no mutation run occurred.
- **Recommendation:** Record corpus replay and mutation runs as separate lanes with the budget used, and keep mutation results out of claims about replay-only commands.
- **Fix with:** none
- **Effort:** S

### BPOZ-20 · P4 · Auxiliary downstream build roots with remote inputs are not gated

- **Area:** Verification
- **Where:** TODO.md (previous open work); libs/*/bench; libs/tls/integrations
- **Problem:** Restored auxiliary build roots still declare remote competitor or oracle inputs. They are not part of the offline gate and have no prerequisite-gated lane.
- **Recommendation:** Add named lanes that require their remote prerequisites explicitly, keep them out of the offline gate, and document why each lane is opted into.
- **Fix with:** none
- **Effort:** L

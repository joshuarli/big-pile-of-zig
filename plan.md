Build a maintained, modular Zig software monorepo by consolidating the Baskingspot ecosystem. Use exactly Zig 0.17.1 throughout the active tree.

Deliver working software, a coherent local dependency graph, useful dogfooding, and a test pyramid with fast leaf workflows. Continue through implementation and verification; do not stop after inventory, scaffolding, or writing a plan.

### 1. Working contract

Work in the destination repository supplied by the user. If none exists, create a local `zig-ecosystem` checkout and prepare commits there. Preserve unrelated work and follow applicable destination instructions and the user’s engineering standards.

Make routine implementation decisions autonomously. Complete migration, integration, verification, documentation, and a final review.

The result must contain its own compiler distributions, standard library, required Zig source dependencies, build inputs, fixtures, and generators. Normal build, lint, test, documentation, and packaging commands must operate without installed Zig, a populated package cache, or outbound networking.

Completing every experimental protocol, replacing upstream Zig, rewriting foreign code into Zig, and reproducing upstream cloud infrastructure are separate projects.

### 2. Inventory everything and freeze provenance

Enumerate https://github.com/baskingspot at execution time, including forks, archived repositories, nested manifests, submodules, generated inputs, and auxiliary tools.

The initial review found 36 repositories:

| Area | Repositories |
| --- | --- |
| Foundations and utilities | `stdx`, `fastmem`, `cli`, `testingx`, `metrics`, `tracy`, `uring` |
| Text, search, and parsing | `utf`, `text`, `encoding`, `aho-corasick`, `toml`, `json5`, `html`, `bencode` |
| Data codecs | `compress`, `image`, `protobuf` |
| Protocols | `tls`, `http`, `quic`, `websocket`, `grpc`, `pg` |
| Developer tools | `ziglint`, `zigdoc`, `docgen` |
| Experimental compiler | `bs` (out of scope; excluded) |
| Supporting material | `skills`, `nix`, `gh-actions`, `zig-docker`, `homebrew-tap`, `site`, `infra`, `.github` |

For every repository, record:

- Immutable source commit and destination.
- License, additional notices, and third-party attribution.
- Declared compiler requirements and actual baseline evidence.
- Production, development, generator, and optional dependency edges.
- Test roots, fixtures, benchmarks, and disposition.

Account for every repository and nested build root. Do not silently omit inconvenient modules.

Create one machine-readable provenance manifest and a concise migration plan. Preserve imported sources in reviewable commits before mechanical migration and semantic changes. Snapshot imports with provenance are sufficient; merging unrelated Git histories is unnecessary.

Converge consumers onto one local implementation of each shared dependency. Keeping several active versions of `testingx`, `stdx`, TLS, or compression does not count as consolidation.

Retain licenses and data notices. Use a neutral fork identity. Delete proprietary Baskingspot logos and other brand image assets from the tree; keep factual upstream attribution in text. Record exclusions. Codec test fixtures are data, not branding, and stay.

Review imported workflows, agent guidance, packaging, and deployment configurations before adapting them. Preserve useful operations material separately without applying infrastructure.

### 3. Establish a simple maintained layout

Prefer one root Zig package with named modules and small build helpers. The root package is the developer checkout, not the external distribution unit: supported libraries are exported as minimal consumer packages (§3A).

| Path | Purpose |
| --- | --- |
| `build.zig`, `build.zig.zon` | Authoritative package and build entry points |
| `build/` | Small helpers for modules, tools, tests, and packaging |
| `libs/<name>/` | Maintained library sources, public root, tests, fixtures, documentation |
| `tools/<name>/` | `ziglint`, `zigdoc`, and `docgen` |
| `tests/` | Cross-module, end-to-end, and offline-closure tests |
| `bench/` | Benchmark entry points and evidence |
| `toolchain/` | Locked compiler archives, signatures, licenses, extraction metadata |
| `vendor/` | Necessary third-party source/data outside the maintained ecosystem |
| `docs/` | Architecture, module catalog, commands, migration evidence |
| `support/` | Optional packaging, CI helpers, skills, operations material |

Adapt names to established destination conventions when appropriate.

Imported Baskingspot libraries become maintained fork code. Do not put everything under an exempt vendor directory and preserve the distributed release machinery unchanged.

Use one monorepo revision as the integration version. Keep upstream versions in provenance. Independently publishing every module is not a prerequisite; independently acquiring supported packages is (§3A).

### 3A. External consumer packages

The complete developer checkout and external library packages have separate distribution requirements. A consumer of a supported public library must acquire only that package and its required dependency set. Named modules and `-Dmodule` selection control compilation, not acquisition: Zig applies manifest `.paths` filtering after fetching a package archive, and a remotely fetched package cannot reach a sibling outside its package root with an escaping `.path`.

Keep one development monorepo, one canonical dependency graph, and one integration release. Generate minimal consumer source archives from that graph for every library supported externally. Each archive contains the package's production sources, required resources and generated data, a generated build wrapper and manifest, license and provenance material, and pinned references to its direct production dependencies. Exclude compiler bundles, the root launcher, unrelated libraries, benchmarks, test fixtures, and development-only tooling.

Independent release management is unnecessary; independent consumption of supported public packages is required. Closely coupled modules may share an archive; the package boundary follows what consumers acquire together. Exported packages use the consumer's compatible pinned Zig compiler and explicit target, optimization, and feature configuration, and never invoke the monorepo launcher.

Preserve shared dependency identity across exports. Export a shared dependency such as `stdx` once per integration release and have all dependent packages reference the same immutable artifact and hash, with consistent option propagation. Do not embed a private copy of every dependency into each leaf. Verify diamonds from an external consumer of generated artifacts, not only inside the monorepo. Heavyweight optional backends need their own package boundary if disabling them must avoid their payload.

Support two acquisition routes: immutable small archives with URL and hash where artifacts are accessible to all builders, and vendoring the selected generated dependency set with one copy of each required package and local paths. A public consumer must not need authenticated access to a private development monorepo. Prove offline operation after declared acquisition and after relocation.

Before broad migration, export one dependency-free leaf and one leaf with a production dependency, build consumers outside the monorepo with the development checkout unavailable, start from empty caches, record requested URLs, transferred bytes, and retained contents, and reject compiler bundles, root archives, unrelated packages, and development-only dependencies. Then repeat with a shared-dependency diamond and offline/relocated builds. Record the evidence as a named verification lane.

### 4. Make the toolchain self-contained

Vendor authenticated official Zig 0.17.1 distributions for:

- macOS aarch64.
- Linux x86_64.
- Linux aarch64.

Verify current official downloads and signatures during import. Record archive checksums, signing-key identity, origin URLs, and licenses.

Store required payloads as ordinary repository content. Submodule pointers, Git LFS pointers without payloads, download-on-first-build scripts, and prewarmed caches do not meet the checkout contract.

Provide a small repository launcher, `./zig`. It must:

- Select the host archive.
- Validate and extract it into an ignored local directory.
- Handle concurrent extraction safely.
- Invoke the bundled executable by absolute path with its matching library directory.
- Reject missing, altered, unsupported, or wrong-version toolchains.
- Never fall back to PATH or download automatically.

Document the small host baseline needed to launch and extract the compiler. Declare runtime services, platform SDKs, and kernel capabilities separately.

Thread the exact compiler and standard-library paths through child processes, linter probes, documentation generation, compiler-oracle tests, C/C++ compilation, and nested example builds. Eliminate dependence on the original checkout’s absolute location.

Use bundled official Zig as the authoritative build/release compiler for the development checkout. Generated consumer packages use the consumer's own compatible compiler (§3A).

Make 0.17.1 the sole active language/toolchain baseline. Retire active 0.16 provisioning and tests with documented dispositions rather than silently acquiring another Zig.

Do not make source-building upstream Zig a prerequisite. Include matching upstream source/test material where existing conformance lanes require it. An experimental compiler lane is out of scope.

Use the pinned compiler’s documentation, standard library, and help output for APIs and options. Audit 0.17 changes to C translation, package storage, build configuration, and optimization-mode spelling. Vendor compatible extracted tool packages such as `translate-c` when needed.

### 5. Own one explicit module graph

Keep named public module imports and explicit direct dependencies. Prevent libraries from importing siblings’ private files or a giant umbrella module that exposes unrelated capabilities.

Preserve useful layering among foundations, codecs, protocol/state-machine libraries, I/O adapters, and tools. Derive exact edges from code.

Avoid forced consolidation into `stdx`, a universal event loop, allocator wrappers, dynamic plugin frameworks, or a new build system.

Have the root build register modules and inject dependencies. Reuse a module instance for each identical complete build configuration, including target, optimization, backend, features, and other compilation-affecting options. Do not merge distinct configurations.

Verify dependency diamonds share the intended identity, especially HTTP/QUIC/gRPC/TLS.

Prefer root-owned modules over unverified sibling path dependencies. If nested manifests remain, prove their containment and packaging rules under 0.17.1.

Separate production, test, host-tool, benchmark, and optional backend edges. Selecting a leaf module must not build the linter, tests, site, compiler, or unrelated stack.

Build generators and linters for the host even during cross-compilation. Construct benchmark dependency graphs with the intended optimization settings throughout.

Generate the module catalog, dependency reporting, and lint/docs import context from the canonical graph. Avoid parallel handwritten graphs.

Support simple leaf selection and reverse-dependent checking. Changes to shared infrastructure may conservatively select the full relevant suite. Prove that a leaf change does not compile unrelated packages.

### 6. Port in dependency order and preserve behavior

Capture available baseline evidence, test inventories, expected failures, public APIs, and representative measurements before changing behavior. Record actual compiler versions and commands. Documentation claims are not executed baselines.

Port independent foundations first. Bring up `testingx` and standalone `ziglint` early, then migrate codecs and protocols in dependency order. Update public API examples and consumers with each shared change.

Changing `minimum_zig_version` strings is insufficient. Audit implementation, tests, build helpers, templates, initializer output, documentation snippets, CI, skills, and subprocess invocations.

Preserve meaningful tests, malformed-input fixtures, fuzz regressions, independent oracle comparisons, platform-specific checks, and benchmark workloads. Account for changed or removed cases individually.

Never replace an independent encoder/decoder oracle with only a roundtrip through this repository.

Separate mechanical moves, compiler migration, dependency unification, and semantic fixes in commits. Avoid unrelated rewrites.

### 7. Make dogfooding real and acyclic

Build `ziglint` from the current tree, then use that artifact to check maintained first-party source, including the linter itself, build helpers, and tool code.

Building the linter must not first require a successful lint invocation of that same artifact.

Prove the wiring with temporary known violations in an ordinary library and separately in the linter’s source. Root lint must report the expected rule and path. Restore the clean tree, then run the newly built artifact’s rule and explanation tests.

Preserve useful rules, documented exceptions, positive/negative fixtures, explanations, and compile checks for suggested replacements. Formatting remains separate. Define explicit treatment for immutable vendor code, generated output, and deliberately invalid fixtures.

Do not invent a broad autofixer.

Fix hidden compiler discovery. Audit calls such as `zig env` in the CLI and `zig test` in documentation probes. Supply the bundled library path for discovery and the bundled executable plus matching stdlib for compilation.

Provide named-module context to lint and docs tools from the build graph. Add a genuine cross-package regression case and invalidate results when dependencies change. Preserve honest AST and semantic-analysis limitations.

Consolidate `ziglint` rule identifiers, explanations, configuration vocabulary, and test fixtures where their meanings match. Share syntax logic when interfaces support it.

Keep explicit semantic adapters and documented differences. A shared compiler AST or merged analyzer is not required. Standalone whole-tree lint remains necessary for code the compiler never analyzes.


Use `testingx` for suitable module tests, fixtures, failure artifacts, and benchmarks. Preserve an independent built-in-runner suite for its runner. Use Zig’s built-in mutation-fuzzing runner where required.

Build `docgen` and `zigdoc` locally. Generate useful offline API documentation and compile examples against local modules. Prefer standalone documentation output for the core workflow.

Update skills and guidance to reference verified local commands. Eliminate instructions to fetch old sibling releases or install global Zig tools.

### 8. Implement the test pyramid

Keep most checks local, deterministic, fast, and independently runnable. Organize by cost and failure isolation.

| Tier | Coverage |
| --- | --- |
| Static checks | Local lint, boundaries, toolchain pin, generated-file freshness |
| Unit | Algorithms, parsers, containers, state machines, allocation failures, malformed inputs, corpus replay, lint fixtures |
| Component/contract | Neighboring public APIs, golden wire/data fixtures, CLI behavior, generators, runner failure propagation |
| Integration/dogfood | Selected multi-module paths over memory or loopback, plus local lint/docs/tool workflows |
| End-to-end | A few complete workflows, relocated offline checkout, isolated consumer builds |

Use separate test executables per module or bounded group. Parallelize independent processes with resource limits; do not add unsafe parallelism inside a runner that relies on global `std.testing` state.

Register and verify every intended test root. Audit inherited guards such as:

    if (b.pkg_hash.len != 0) return;

Changing package ownership must not silently omit tests, examples, or benchmarks.

Zig’s lazy analysis means importing an umbrella root does not prove every test or generic API was exercised. Include representative public generic instantiations.

Require nonzero executed tests for selected jobs. Unknown modules and unmatched leaf filters fail. Report passed, failed, skipped, flaky, unsupported, and not-run states distinctly.

Required CI uses one attempt, or otherwise treats retries as diagnostics without erasing failures.

Exercise boundaries: truncated and oversized input, partial I/O, backpressure, deadline expiry, cancellation, shutdown, and allocation failure where relevant. Prefer injected clocks and in-memory state-machine drivers to sleep-based socket tests.

Keep a few purposeful vertical slices:

- Image plus compression.
- Text plus Unicode/encoding.
- TLS plus HTTP.
- HTTP plus WebSocket or gRPC, with protobuf where appropriate.
- Tools processing the repository’s own source.

Use local credentials and deterministic inputs.

Keep interoperability, external services, compiler conformance, long mutation fuzzing, and performance measurements in named additional lanes. Preserve their sources/configuration and declare prerequisites.

Ordinary unit tests must not require PostgreSQL, Docker, QEMU, AWS, internet services, or every foreign-language oracle.

Replay historical fuzz failures in the fast base. Actual mutation fuzzing must report budgets, seeds, and retained artifacts. Corpus replay does not count as mutation fuzzing.

Verify inherited fuzz-wrapper failure handling under 0.17.1. An intentionally failing fuzz target must fail the lane and preserve its diagnostic/reproducer.

Performance evidence must state host, CPU, target, compiler, mode, workload, repetitions, and variability. Measure clean/incremental build time, representative test/lint time, and relevant runtime baselines. Avoid noisy shared-runner thresholds and unsupported speedup claims.

### 9. Close the dependency surface honestly

Inspect lazy dependencies, nested manifests, flags, examples, benchmark roots, generators, and downloads.

Vendor every required Zig dependency, including third-party integration code such as `zio`, and all inputs needed by advertised offline workflows.

Include Unicode regeneration data with its license. Keep generated files reproducible, with pinned inputs and a verification command. Normal generators must not fetch changing upstream data.

Preserve useful vendored C/C++ code such as Tracy’s client. Use the bundled toolchain where supported.

TLS needs an explicit profile decision. Preserve the native backend’s development-only status unless separate evidence changes it.

Keep a production-intended profile using a pinned, locally supplied OpenSSL or AWS-LC backend and necessary build inputs. Prefer one supported bundled production backend over adding several integrations. Declare required host build utilities.

Do not silently substitute native crypto to make a production lane appear self-contained. Do not assume upstream qualification automatically applies to the fork.

Other inherited host-linked or experimental integrations may remain separately named capabilities with prerequisites and status. Undeclared system installations cannot satisfy an offline gate. Missing prerequisites are not passing tests.

Preserve independent oracle lanes without making their entire toolchain universe mandatory for daily development. Identify bundled inputs and independently provisioned executables precisely. Scope self-containment claims to actual verified workflows.

Consolidate CI into local scripts/workflows. Retire cross-repository dependency-push machinery. Keep Nix, Docker, package-manager adapters, deployment material, and cloud benchmarking optional.

### 10. Provide predictable commands

Implement and document an equivalent compact interface:

    ./zig version
    ./zig build check
    ./zig build test-unit
    ./zig build test-unit -Dmodule=stdx
    ./zig build test-component -Dmodule=http
    ./zig build test-integration
    ./zig build test-e2e
    ./zig build lint
    ./zig build lint-proof
    ./zig build docs
    ./zig build bench -Dmodule=fastmem
    ./zig build fuzz -Dmodule=http
    ./zig build graph
    ./zig build export
    ./zig build export-check
    ./zig build offline-check

These are desired interfaces, not assumptions about existing targets.

Keep the default check a fast offline gate. Make longer and capability-specific lanes separately selectable.

Provide a full campaign verification command that enumerates required lanes and fails when one did not run.

Document how a fresh external consumer imports one named module from a generated minimal package without inheriting the development graph (§3A).

### 11. Prove checkout-level self-containment

Run the final proof in a disposable fresh checkout, then repeat relevant checks after relocating it:

1. Start with empty compiler and package caches, including global and local package storage.
2. Remove usable external Zig installations and put a failing sentinel named `zig` on PATH.
3. Disable outbound networking while allowing loopback for local fixtures.
4. Extract and use only the locked bundled toolchain.
5. Build all applicable modules/tools and execute promised offline static, unit, component, integration, documentation, and packaging gates.
6. Exercise backend and feature configurations that can introduce dependencies.
7. Confirm no subprocess reaches the sentinel or an undeclared compiler/stdlib installation.
8. Verify missing or corrupted toolchain payloads fail without downloading or falling back.
9. Verify packaged artifacts contain their declared dependency closure, including inputs omitted by old package path lists.
10. Verify isolated leaf consumption succeeds without building unrelated development targets.
11. From empty caches, verify an external consumer acquires only generated package archives and their pinned production dependencies. Record requested URLs, transferred bytes, and retained contents; reject compiler bundles, root archives, unrelated libraries, and development-only dependencies.
12. Exercise a shared-dependency diamond from the generated artifacts and repeat acquisition offline and after relocation. For private development repositories, prove the vendored selected-package route with one copy of each required package.

Execute native gates on Linux x86_64 and macOS arm64 before certifying both. Run Linux arm64 where available.

Distinguish native execution, cross-compilation, and unverified support. Linux-only checks require suitable Linux capabilities.

If a host, service, access restriction, or upstream defect prevents a gate, finish everything else and provide an exact reproducible handoff. Do not call partial verification complete.

### 12. Sequence, review, and deliver

Proceed in reviewable checkpoints:

1. Freeze inventory, provenance, licenses, and baseline test inventory.
2. Bundle the compiler and prove a trivial offline build.
3. Export one dependency-free leaf and one leaf with a production dependency; prove external acquisition from generated packages (§3A) before broad migration.
4. Establish the graph and migrate foundations plus test/lint tooling.
5. Migrate remaining modules and consumers in dependency order.
6. Unify dogfooding, documentation, fixtures, and cross-module paths.
7. Close dependency edges and backend profiles; run native and offline gates.
8. Remove obsolete active coordination machinery and independently review the result.

Keep `plan.md` as the concise execution record. Commit completed increments. Continue through routine decisions without unnecessary approval pauses.

Before completion, take a second look for hidden downloads, system Zig calls, duplicate module identity, unregistered tests, swallowed failures, broad suppressions, disabled gates, stale guidance, unsupported performance or production claims, and consumer acquisition payloads that include unrelated code.

Deliver the working repository plus:

- Complete upstream-to-destination inventory with immutable refs and exclusions.
- Module graph, supported host/backend matrix, and command surface.
- Before/after test accounting, including dispositions for changed or removed tests.
- Native, offline, and consumer verification commands and results.
- Representative measurements with appropriate qualifications.
- Consolidation decisions and any genuine remaining blockers.

Do not report success based on imported directories, formatting-only changes, empty test selections, or builds that depend on a developer’s warm cache.

### Execution record

Current status on macOS arm64 with bundled Zig 0.17.1:

- Imported 35 in-scope repositories at pinned commits; `bs` excluded. Provenance is in `provenance.json` and `docs/provenance.md`. Brand images were deleted and ignored; codec corpus fixtures were retained.
- Vendored three official compiler archives with signatures and SHA256 manifest; `./zig` extracts atomically into `.work/toolchain/` with no PATH fallback.
- One local path-dependency graph, 24 libraries plus tools and pinned third-party inputs; all active manifests pin 0.17.1 and use local paths.
- Ported the 0.16 baselines to 0.17.1 (removed `**`, `std.meta.fields`, old AST/ZON/allocator APIs, `pkg_hash` test guards). All registered unit roots pass; cross-module component, integration and e2e tests pass.
- Dogfooding uses the locally built ziglint with bundled compiler context; the violation-proof lane passes. Locally built docgen emits offline API JSON.
- External consumer packages are generated from the same graph; an isolated consumer builds from a 1.8 MiB acquired closure. Fresh/relocated offline gates pass with an external-compiler sentinel and a corrupted-payload rejection check.
- Native Linux x86_64 and arm64 gates, a pinned production TLS backend, minisign verification and archive-host acquisition remain open; see `TODO.md`. Do not call the work fully certified until those are closed.
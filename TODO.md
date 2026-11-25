Prefix: BPOZ
Next: 73

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.
### BPOZ-1 · P1 · Exported packages drop production build behavior, so tf cannot consume fastmem or multi-module packages

- **Area:** Consumer exports
- **Where:** scripts/export.py:10-45,85-122; libs/fastmem/build.zig:58-170,213-251; libs/tracy/build.zig:98-142; libs/tls/build.zig:69-148; libs/quic/build.zig:16-84; scripts/consumer-check.sh:13-74
- **Problem:** The exporter writes a uniform wrapper around src/root.zig from regex-inferred dependencies and module names. It omits fastmem_options and the target-specific dispatch objects, tracy_options and the vendored C client, tls build_options and its crypto wiring and extra modules, and exports only quic instead of quic, quic-tls and quic-io. Dependency paths resolve against the process cwd at scripts/export.py:25 instead of the manifest parent. Unproven in this session beyond source reading and the review's isolated reproduction: no external fastmem operation has been built or run.
- **Recommendation:** Share each package's real production build logic between the development checkout and exported consumption: copy the actual build inputs and rewrite only the local dependency paths. Preserve module names, source roots, options, resources, foreign sources, linkage and feature propagation. Acceptance: an external consumer outside the development checkout imports and exercises fastmem on macOS arm64, cross-compiles for Linux x86_64, consumes quic-io, and builds configurable tracy and tls modules, with the original target and dispatch settings visible in the exported build.
- **Fix with:** architect
- **Effort:** L
- **Design:** docs/rfc/BPOZ-1-consumer-export-build-semantics.md

### BPOZ-5 · P2 · External consumer proof runs inside the development checkout with its compiler

- **Area:** Consumer exports and verification
- **Where:** scripts/consumer-check.sh:1-94; build.zig:46-55
- **Problem:** The consumer is created under the original repository's .work and invokes the original repository's launcher. The four selected packages also avoid fastmem options, generated option modules, configurable backends and multi-module packages. The small measured payload proves that closure only, not that the 24 generated packages are usable.
- **Recommendation:** Build the consumer from a committed-tree snapshot outside the development graph, using a compiler path owned by the consumer, and cover the fastmem, multi-module and configurable cases. Keep the acquisition checks that reject escapes and compiler payloads.
- **Fix with:** isolate-effects
- **Effort:** M

### BPOZ-11 · P2 · The native crypto backend is not qualified for production, and the root still defaults to host libcrypto

- **Area:** XSH campaign M3
- **Where:** build.zig:5,18; libs/tls/build.zig:48-54,85-121; libs/tls/PRODUCTION_READINESS.md; libs/tls/src/crypto; docs/architecture.md; laputa-systems/graviola@6c51949
- **Problem:** The owner chose the pure-Zig native backend as the only production crypto backend; no libcrypto ships. The root defaults to crypto=.auto and links host libcrypto, and native is marked development-only: no performance measurement, no independent review, no Ed25519 CertificateVerify, and no differential evidence against a reference outside OpenSSL.
- **Recommendation:** Make native the root default and remove libcrypto from every production profile; keep OpenSSL, AWS-LC and BoringSSL only as test-lane oracles. Qualify native with: Wycheproof for every primitive the client uses (X25519, ML-KEM-768 hybrid, P-256, P-384, ECDSA, Ed25519, RSA PKCS#1 and PSS verify, AES-GCM, ChaCha20-Poly1305, HKDF, SHA-2); a differential fuzz lane against laputa-systems/graviola built at the pinned commit; dudect-style timing tests for secret-dependent operations; Ed25519 CertificateVerify; and measured throughput and handshake cost against graviola. Record evidence in PRODUCTION_READINESS.md. Stop point: the production label needs the owner's sign-off once the evidence is recorded.
- **Fix with:** architect
- **Effort:** L

### BPOZ-12 · P2 · Native gates ran only on macOS arm64

- **Area:** Crypto and CI
- **Where:** docs/architecture.md host matrix; TODO.md (previous open work)
- **Problem:** The bundled Linux aarch64 compiler ran natively in an Alpine 3.23.8 VM. ./zig build test-unit -Dmodule=uring --summary all passed all 31 tests. The fastmem lane failed the libc resolution case tracked in BPOZ-22. The x86_64 launcher and signature path ran under emulation, and native x86_64 coverage still needs a host.
- **Recommendation:** Run the native gates on Linux aarch64 in an OrbStack Docker container on the macOS host and on Linux x86_64 under its Rosetta emulation, then on a real x86_64 host when one is available. Record each result in the structured evidence file with host, target, backend, compiler and whether the run was native or emulated.
- **Fix with:** none
- **Effort:** L

### BPOZ-14 · P2 · The repository has no active root CI workflow

- **Area:** Crypto and CI
- **Where:** .github/workflows (no active root workflow in commit 1f48184); docs/architecture.md
- **Problem:** Imported workflows under library directories do not provide repository-level CI. A passing local run is not checked on a clean Linux host, and no lane result is bound to a push.
- **Recommendation:** Add a root workflow that runs the committed-tree offline gate and, once Linux hosts are available, the native lanes, recording the structured results file as an artifact. This is filed for a later owner-directed change; no workflow was edited in the current pass.
- **Fix with:** none
- **Effort:** M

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
- **Where:** libs/quic/examples/hq.zig:626-658; scripts/offline-check.sh
- **Problem:** A macOS arm64 offline aggregate using Zig 0.17.1 failed the hq loopback case that drops two datagrams out of every five in each direction, with build seed 0xd7be2da6. The failure was in exchangeThrough reading the response. Running the QUIC package alone with the same sandbox and caches passed all 18 hq tests. Timing or another shared input is suspected, but the cause is unproven.
- **Recommendation:** Reproduce the failure with the aggregate under a controlled load, retain the failing relay trace, and repair the test or protocol behavior without removing the packet-loss scenario.
- **Fix with:** root-cause
- **Effort:** M

### BPOZ-25 · P2 · zio is not exported as a consumer package

- **Area:** XSH campaign M0
- **Where:** scripts/export.py; build/catalog.zig (zio support_vendor entry); vendor/zio; docs/consumer-export.md
- **Problem:** Every XSH prerequisite library that does I/O runs on zio, but the exporter only emits libs/ packages, so an external consumer cannot acquire zio from the generated set.
- **Recommendation:** Export vendor/zio as its own generated package with its license and provenance, using the BPOZ-1 build-semantics route. Acceptance: export-check builds an external consumer that imports zio from the exported package and runs a task group whose cancelled member finishes with error.Canceled.
- **Fix with:** none
- **Effort:** M

### BPOZ-26 · P2 · http always acquires quic although h1 and h2 consumers never use it

- **Area:** XSH campaign M0
- **Where:** libs/http/build.zig:37-61,125; libs/http/build.zig.zon:44-45; libs/http/src/h3/engine/quic.zig; build/graph_data.zig
- **Problem:** http declares quic as a production dependency for its HTTP/3 engine, so every consumer of the exported http package acquires quic and its TLS wiring even when it only needs HTTP/1.1 and HTTP/2.
- **Recommendation:** Make the h3 QUIC engine an optional, lazily resolved edge behind a build option that defaults off for consumers. Acceptance: an exported http consumer without the option acquires no quic package; with the option the h3 engine and its tests still build and pass; ./zig build graph shows the edge as optional.
- **Fix with:** architect
- **Effort:** M

### BPOZ-27 · P2 · No milestone gate harness builds standalone consumers from exported packages

- **Area:** XSH campaign M0
- **Where:** scripts/consumer-check.sh; scripts/verify.sh; docs/roadmap.md (Milestones, Working the campaign); tests/
- **Problem:** Each campaign milestone is gated by standalone consumer programs, but nothing builds a consumer from exported packages for TLS, HTTP and zio, and there is no place or command for milestone gates.
- **Recommendation:** Add tests/gates/<milestone>/<consumer>/ and scripts/gate.sh M<n>, reusing consumer-check isolation: copy the exported closure outside the checkout, empty caches, no network, then relocate and repeat. Register each milestone gate as a verify lane. Acceptance: the M0 consumer imports tls (native crypto), http and zio from exported packages and completes an h2 request over TLS against an in-process loopback server, fresh and relocated.
- **Fix with:** none
- **Effort:** M

### BPOZ-28 · P2 · No executable record of XSH behavior exists for libraries to qualify against

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:tests/xsh/stdlib/; xsh@88c37ad:tests/runtime/; xsh@88c37ad:tests/fs_transfer/; xsh@88c37ad:docs/SPEC.md; ~/repos/laputa-systems/xsh
- **Problem:** Campaign tickets name XSH requirements in prose. Without fixtures captured from XSH itself, an agent cannot tell whether a library matches XSH, and qualification drifts to whatever the agent believes.
- **Recommendation:** Add scripts/xsh-oracle.sh: build Rust XSH at the roadmap baseline in a scratch worktree of ~/repos/laputa-systems/xsh, run a probe .xsh script and record stdout, stderr, exit status and listed filesystem effects. Store cases as tests/xsh-contract/<lib>/<case>/ with probe.xsh, inputs, expected.zon and an origin field naming the XSH test or spec section. Add a testingx helper that loads cases. Acceptance: rerunning the oracle reproduces committed cases byte for byte, and a pilot set of digest cases (fixed inputs through each hash) loads and passes in a BPZ test.
- **Fix with:** architect
- **Effort:** M

### BPOZ-29 · P2 · Donor imports have no repeatable procedure or provenance record

- **Area:** XSH campaign M1
- **Where:** provenance.json (third_party_inputs); docs/provenance.md; docs/roadmap.md (Donor code); scripts/check.sh
- **Problem:** About thirty donor repositories will be imported across sessions. Without one procedure, imports differ in what they keep, how licenses and fixtures are recorded, and whether the donor's own tests were run first.
- **Recommendation:** Add a donors array to provenance.json (name, url, commit, license, notices, destination, included and excluded paths, fixture budget) and scripts/import-donor.py that fetches the pinned commit into .work/imports, copies only included paths and verifies license files. Make scripts/check.sh fail when a donor destination lacks its license or provenance entry. Acceptance: importing deatil/zig-sm3 twice yields an identical tree, and removing its LICENSE fails ./zig build check.
- **Fix with:** none
- **Effort:** S

### BPOZ-30 · P2 · Fault injection and deterministic test utilities are missing for failure-path qualification

- **Area:** XSH campaign M1
- **Where:** pedronaugusto/shakedown@30e1134:src/FaultIo.zig; pedronaugusto/shakedown@30e1134:src/every/fault.zig; tigerbeetle/tigerbeetle@7d7d78c:src/testing/exhaustigen.zig; tigerbeetle/tigerbeetle@7d7d78c:src/stdx/testing/snaptest.zig; tigerbeetle/tigerbeetle@7d7d78c:src/stdx/prng.zig; libs/testingx
- **Problem:** Campaign libraries must prove behavior under short I/O, injected errors, cancellation and allocation failure, and failure seeds must survive toolchain changes. testingx has no fault layer over real std.Io, no exhaustive choice enumerator and no frozen PRNG.
- **Recommendation:** Import shakedown's FaultIo and everyFault as libs/shakedown over zio's std.Io, and extract exhaustigen, snaptest and the frozen PRNG into libs/testingx. Acceptance: an everyFault test over a real file write, sync and rename reports every injected fault site with its seed and asserts that no partial destination file remains after any failure.
- **Fix with:** none
- **Effort:** M

### BPOZ-31 · P2 · No owned subprocess library provides XSH process, job and terminal semantics

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:src/runtime/process.rs; xsh@88c37ad:src/runtime/spawn.rs; xsh@88c37ad:src/runtime/signal.rs; xsh@88c37ad:tests/runtime/process.rs; xsh@88c37ad:tests/runtime/signal_storm.rs; xsh@88c37ad:tests/core_compat_extra/pty.rs; xsh@88c37ad:tests/xsh/process-stream-ownership.xsh; pedronaugusto/conduit@17c3270:src/child/contract.zig; rockorager/rush@1da97fb:src/host/RealHost.zig
- **Problem:** XSH needs process groups, sessions, terminal handoff, redirections, concurrent pipe draining, bounded capture, reaping, SIGPIPE interpretation, inherited signal dispositions, cancellation escalation and descriptor hygiene. Nothing in this tree provides them.
- **Recommendation:** Create libs/process from conduit run over zio's std.Io (extract its child lifecycle code if it cannot run without reactor), plus rush's signal-mask, process-group and foreground-terminal code and its job-control scenarios. Add stop notification, joining an existing process group, supplementary groups and a single status owner that every reaper defers to. Acceptance: conduit's exchange and descendant tests pass; post-fork setup allocates nothing and takes no lock (asserted by test); cancellation never signals a reaped PID; large simultaneous stdout and stderr drain without deadlock; ported XSH process cases in tests/xsh-contract/process pass on macOS arm64 and Linux.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-32 · P2 · No kernel-confined rooted filesystem layer exists

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:crates/xsh-root/README.md; xsh@88c37ad:crates/xsh-root/src/linux.rs; xsh@88c37ad:crates/xsh-root/src/macos.rs; xsh@88c37ad:crates/xsh-root/src/mutate.rs; xsh@88c37ad:tests/xsh/stdlib/fs_root_methods.xsh; xsh@88c37ad:tests/xsh/stdlib/fs_root_write_atomic.xsh; pedronaugusto/airlock@8019c0e:src
- **Problem:** XSH confines every rooted operation with openat2 RESOLVE_BENEATH on Linux and O_RESOLVE_BENEATH on macOS and publishes files by staged replacement. Path normalization with a prefix check is not equivalent, and no library here does either.
- **Recommendation:** Create libs/rootfs: descriptor-relative open, stat, mkdir, rename, unlink, symlink and readlink under a root descriptor with kernel confinement, plus staged publication with replace, create and keep policies from airlock. Acceptance: a symlink-swap race test cannot escape the root on either platform; publication leaves either the old or the new file after a fault at every site (shakedown); ported fs_root cases pass.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-33 · P2 · File metadata (xattrs, ACLs, sparse extents) has no descriptor-based implementation

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:src/modules/fs/xattr.rs; xsh@88c37ad:src/modules/fs/meta.rs; xsh@88c37ad:tests/xsh/stdlib/fs_xattr.xsh; xsh@88c37ad:tests/fs_transfer/metadata.rs; pmarreck/xattr_stream@e721f36:src/xattr_stream.zig; pmarreck/difz@7f621a7:src/native_sparse.zig; pmarreck/difz@7f621a7:src/native_acl.zig
- **Problem:** XSH reads and preserves xattrs, ACLs and sparse layout. The donor code is path-based, so it cannot prove that it addresses the inode the rooted layer already checked.
- **Recommendation:** Add metadata to libs/rootfs: xattr_stream's adapters and size-race retries with fgetxattr, fsetxattr, flistxattr and fremovexattr added and raw native names; difz's sparse-extent and ACL code with an explicit allocator ownership contract and descriptor-based ACL calls. Acceptance: a value that changes size during retrieval yields its distinct outcome; physical holes survive a copy (Linux and macOS); Linux ACL readback matches setfacl fixtures; ported fs_xattr cases pass.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-34 · P2 · No tree transfer engine provides XSH copy, preservation and recovery semantics

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:crates/xsh-root/src/transfer.rs; xsh@88c37ad:crates/xsh-root/src/transfer/; xsh@88c37ad:tests/fs_transfer/; xsh@88c37ad:docs/ARCHITECTURE.md
- **Problem:** XSH's transfer layer handles hardlinks, sparse data, mount identity, bounded workers, staging, collision planning, replacement and quarantine and recovery journals. The rooted layer and metadata primitives alone do not provide it.
- **Recommendation:** Add a transfer module to libs/rootfs built on the rooted layer and metadata ticket. Port the tests/fs_transfer suites (copy, tree, metadata, preservation, publication, interruption, recovery, policy) as contract cases. Acceptance: those ported cases pass on Linux and macOS, and an interruption at every fault site recovers to a state the recovery journal accepts.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-35 · P2 · Unix and Linux system interfaces XSH calls have no owned implementation

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:src/modules/linux.rs; xsh@88c37ad:src/modules/linux/; xsh@88c37ad:src/modules/unix.rs; xsh@88c37ad:src/modules/unix/; xsh@88c37ad:src/modules/user.rs; xsh@88c37ad:src/modules/group.rs; xsh@88c37ad:src/modules/process/rlimit.rs; xsh@88c37ad:src/modules/process/sched.rs; xsh@88c37ad:src/runtime/confinement.rs; xsh@88c37ad:src/runtime/cgroup.rs; xsh@88c37ad:src/runtime/namespace.rs; xsh@88c37ad:tests/xsh/stdlib/linux_*.xsh; xsh@88c37ad:tests/linux_priv.rs
- **Problem:** XSH exposes mounts, swaps, modules, namespaces, capabilities, IPC, scheduling and limits, netlink and ioctls, devices and storage, sampling, PID1 and subreaper supervision, cgroups, Landlock and account queries. std.posix covers little of it.
- **Recommendation:** Create libs/sys with only the calls XSH makes, grouped by the XSH module files above. Use zoptia/zoptia0netlink only as a wire-format and test reference. Acceptance: ported linux_* and unix_* cases pass in the Linux Docker lane, privileged cases run in a privileged container and report not-run elsewhere, and macOS builds the portable subset.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-36 · P2 · Strict JSON with XSH policies and JSON Lines streaming is missing

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:src/modules/json.rs; xsh@88c37ad:src/modules/codec.rs; xsh@88c37ad:src/modules/codec/sequence.rs; xsh@88c37ad:tests/xsh/stdlib/json.xsh; xsh@88c37ad:tests/xsh/stdlib/codec-sequences.xsh
- **Problem:** XSH needs strict JSON encode and decode with duplicate-key rejection, numeric range rules, resource budgets, structured errors and incremental JSON Lines. libs/json5 is a different language and cannot stand in.
- **Recommendation:** Create libs/json over std.json's scanner with an event and sink interface (no intermediate generic tree), XSH's duplicate and numeric policies, budgets and a JSON Lines reader. Acceptance: ported json and codec-sequences cases pass; a malformed later JSON Lines record fails after earlier records were delivered; JSONTestSuite cases match strict expectations.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-37 · P2 · YAML 1.2 with bounded multi-document streaming is missing

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:src/modules/codec.rs; xsh@88c37ad:src/modules/codec/config.rs; xsh@88c37ad:src/modules/codec/sequence.rs; xsh@88c37ad:tests/xsh/stdlib/config-codecs.xsh; kmoneil/yaml.zig@93c8a60:src/Reader.zig
- **Problem:** XSH decodes and emits YAML 1.2 with its supported alias and merge behavior and streams documents incrementally. The donor parser takes a complete slice.
- **Recommendation:** Create libs/yaml from kmoneil/yaml.zig with a document framer that handles directives, quoted and block scalars and document markers over a bounded reader, plus XSH's alias, duplicate-key, integer, tag and key policies. Acceptance: the YAML test suite runs with the donor's empty skip list; a malformed third document fails after two were delivered; ported YAML cases pass.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-38 · P2 · TOML 1.1 input forms XSH accepts are not verified against libs/toml

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:src/modules/codec/config.rs; xsh@88c37ad:tests/xsh/stdlib/config-codecs.xsh; libs/toml
- **Problem:** XSH accepts tested TOML 1.1 input forms. libs/toml targets TOML 1.0 and has not been checked against them.
- **Recommendation:** Add the TOML 1.1 forms XSH accepts and an event interface matching libs/json. Acceptance: ported TOML cases pass, and toml-test 1.1 valid and invalid cases match.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-39 · P2 · INI parsing and emission with XSH policies is missing

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:src/modules/ini.rs; xsh@88c37ad:tests/xsh/stdlib/ini.xsh; ziglibs/ini@d5b8233:src
- **Problem:** XSH parses and emits INI with its own value policies. No INI library exists here.
- **Recommendation:** Create libs/ini from ziglibs/ini with a configurable line limit in place of the hardcoded 4096 bytes, XSH value policy and an emitter. Acceptance: ported ini cases pass, including an over-limit line error.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-40 · P2 · Streaming CSV and TSV is missing

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:src/modules/codec/table.rs; xsh@88c37ad:tests/xsh/stdlib/codec-table.xsh; matthewtolman/zig_csv@06b1864:src
- **Problem:** XSH streams CSV and TSV records with malformed-input errors. No CSV library exists here.
- **Recommendation:** Create libs/csv from zig_csv migrated to Zig 0.17.1. Acceptance: zig_csv's chunk-boundary tests pass; a quoted final field at EOF is completed; ported codec-table cases pass.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-41 · P2 · No regex engine matches XSH's regex-lite text semantics

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:src/modules/regex.rs; xsh@88c37ad:third_party/regex-lite; xsh@88c37ad:tests/xsh/stdlib/regex.xsh; xsh@88c37ad:tests/xsh/regex-literals.xsh; zoptia/zoptia0regex@a8127d6:test; pedronaugusto/spectra@70a5326:src/regex_suite_test.zig
- **Problem:** XSH's text regex follows Rust regex-lite: its syntax, UTF-8 and ASCII rules, captures, empty matches, replacement syntax and errors. Neither donor matches it as is.
- **Recommendation:** Import both candidates into .work, run each against regex-lite's own test corpus plus ported XSH cases, and record the pass counts in the commit. Import the better one as libs/regex and adapt it until all ported cases pass. Acceptance: ported regex cases pass and the engine's resource limits reject a pathological pattern within a bound.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-42 · P2 · No byte-oriented POSIX BRE and ERE engine matches XSH

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:src/modules/regex/posix.rs; xsh@88c37ad:third_party; xsh@88c37ad:tests/xsh/stdlib/regex.xsh
- **Problem:** XSH's POSIX matching is musl's byte-oriented BRE and ERE with leftmost-longest semantics. Host regcomp differs per platform, and the text engine uses leftmost-first.
- **Recommendation:** Vendor the musl-derived engine XSH uses under vendor/musl-regex, compiled by Zig, behind libs/posix-regex. Acceptance: identical results on macOS and Linux, and ported POSIX cases pass, including one where leftmost-longest and leftmost-first captures differ.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-43 · P2 · Ignore-aware lazy directory walking is missing

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:src/modules/fs.rs; xsh@88c37ad:src/modules/fs/scan.rs; xsh@88c37ad:Cargo.toml (laputa-ignore 0.4.33); xsh@88c37ad:tests/xsh/stdlib/path_glob.xsh; dmtrKovalenko/zlob@50335fe:src
- **Problem:** XSH walks lazily with .gitignore hierarchy, global excludes, .ignore, .fdignore and hidden-file policy over raw-byte paths. Generic glob matching is not enough.
- **Recommendation:** Create libs/walk from zlob, keeping its LICENSE in the exported paths. Align ignore precedence, ordering, raw paths, case sensitivity and error reporting with XSH and run it over rootfs descriptors. Acceptance: zlob's git differential tests pass, and ported walk and glob cases pass, including a non-UTF-8 name.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-44 · P2 · Diff and patch with git headers and rooted application are missing

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:src/modules/diff.rs; xsh@88c37ad:src/modules/patch.rs; xsh@88c37ad:tests/xsh/stdlib/diff.xsh; xsh@88c37ad:tests/xsh/stdlib/patch.xsh; pedronaugusto/parallax@6a2e6d1:src
- **Problem:** XSH computes diffs and applies unified and git patches with modes, renames and rooted publication. No library here does.
- **Recommendation:** Create libs/patch from parallax's diff, unified output and patch parsing. Add git extended-header policy and application through libs/rootfs publication. Acceptance: parallax's git and GNU patch reference corpora pass, and ported diff and patch cases pass, including a rejected hunk that leaves the target unchanged.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-45 · P2 · The XSH hash and crypt surface is not provided as one library

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:src/modules/hash.rs; xsh@88c37ad:src/modules/crypto.rs; xsh@88c37ad:tests/xsh/stdlib/hash.xsh; xsh@88c37ad:tests/xsh/stdlib/crypto.xsh; deatil/zig-sm3@2d7ae4c; jcollie/zig-passlib@2105885
- **Problem:** XSH exposes MD5, SHA, BLAKE, SHAKE, SM3, checksum and crypt formats. std.crypto lacks SM3 and crypt schemes.
- **Recommendation:** Create libs/digest over std.crypto plus zig-sm3 and the SHA-crypt, MD5-crypt and DES schemes XSH uses from zig-passlib. Acceptance: published vectors pass for every algorithm, and ported hash and crypto cases pass.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-46 · P2 · Platform directory discovery with Rust directories naming is missing

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:Cargo.toml (directories 6.0.0); xsh@88c37ad:src/runtime/value.rs; ziglibs/known-folders@c7a8a19:known-folders.zig
- **Problem:** XSH resolves user and project directories with the Rust directories crate's naming and edge cases.
- **Recommendation:** Create libs/dirs from known-folders plus an adapter for qualifier, organization and application naming, templates, data, state and runtime locations, and unset, empty or relative environment values. Acceptance: ported cases match on macOS and Linux for each environment edge case.
- **Fix with:** reference-parity
- **Effort:** S

### BPOZ-47 · P2 · Calendar, time zone, locale and numeric formatting adapters are missing

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:src/modules/time.rs; xsh@88c37ad:src/modules/time_calendar_tests.rs; xsh@88c37ad:src/modules/locale.rs; xsh@88c37ad:src/modules/numeric.rs; xsh@88c37ad:tests/xsh/stdlib/time.xsh; xsh@88c37ad:tests/xsh/stdlib/locale.xsh; xsh@88c37ad:tests/xsh/stdlib/numeric.xsh; rockorager/zeit@da33636
- **Problem:** XSH formats and parses dates with time zones, uses host locale behavior and formats long-double values through platform interfaces.
- **Recommendation:** Create libs/datetime from zeit with explicit host adapters for locale, mktime and long-double formatting. Acceptance: time_calendar_tests cases are ported and pass, and ported time, locale and numeric cases pass on macOS and Linux.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-48 · P2 · Gzip and zstd options and metadata do not cover XSH's contract

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:crates/xsh-archive/src/compression.rs; xsh@88c37ad:src/modules/compression.rs; xsh@88c37ad:tests/xsh/stdlib/compression.xsh; libs/compress/src/flate/encode.zig:1407; libs/compress/src/zstd/encode.zig:41; libs/compress/src/gzip/decode.zig; pedronaugusto/warp@3e4b013:src
- **Problem:** XSH accepts gzip levels 0-9 (default 6) and zstd levels -131072 to 22 (default 6) and reads and writes gzip filename and mtime. The encoders accept only a few levels, and the gzip decoder drops metadata and caps name fields at 512 bytes.
- **Recommendation:** Extend libs/compress: every gzip level, warp's gzip metadata API and wide-range zstd encoder with default 6, configurable metadata limits that report truncation, and concatenated-member decoding under per-member workspace limits. Acceptance: reference zstd and gzip decode every level's output; ported compression cases pass; no requested level is silently mapped to another.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-49 · P2 · Unicode width, whitespace, case and invalid-byte policies are unverified against XSH

- **Area:** XSH campaign M1
- **Where:** xsh@88c37ad:src/modules/text.rs; xsh@88c37ad:src/runtime/text_bytes.rs; xsh@88c37ad:src/modules/tui.rs; xsh@88c37ad:tests/xsh/stdlib/text.xsh; libs/text; libs/utf
- **Problem:** libs/text and libs/utf implement Unicode broadly, but XSH's exact width, whitespace, case mapping and invalid-byte handling have not been compared.
- **Recommendation:** Port XSH's text cases and add oracle probes for width, trimming, case and invalid UTF-8. Fix differences in libs/text or libs/utf behind explicit policy options. Acceptance: all ported text cases pass.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-50 · P2 · No external conformance drivers run the same checks against Rust XSH and Zig consumers

- **Area:** XSH campaign M1
- **Where:** yottayoshida/sideeye@fdc8c9d:src/engine/judge.zig; jcollie/zig-expect@070c621; xsh@88c37ad:tests/core_compat_extra/pty.rs
- **Problem:** Crash-point and terminal behavior must be judged by tools independent of both implementations, and the donor family's agreement with itself is correlated evidence.
- **Recommendation:** Import sideeye as tools/sideeye with a metadata checker for mode bits, and zig-expect as libs/expect. Acceptance: sideeye explores Rust XSH's atomic write at the baseline and records zero violations; a seeded fault produces a replayable violation; a zig-expect test drives an interactive child through a PTY within a whole-call timeout.
- **Fix with:** none
- **Effort:** M

### BPOZ-51 · P2 · The M1 gate consumers do not exist

- **Area:** XSH campaign M1
- **Where:** tests/gates/; scripts/gate.sh; docs/roadmap.md (Milestones)
- **Problem:** M1 is done only when standalone consumers built from exported packages exercise its libraries together, without XSH types.
- **Recommendation:** Write three consumers under tests/gates/M1/: a filesystem tool (rooted copy of a tree with raw-byte names, links, xattrs and sparse files, interrupted and recovered), a process supervisor (pipeline with concurrent large output, signals, child races and descriptor pressure), and a streaming data transformer (JSON Lines, CSV and YAML with a malformed record, backpressure and early close). Acceptance: scripts/gate.sh M1 passes fresh and relocated on macOS arm64 and in the Linux Docker lane.
- **Fix with:** none
- **Effort:** L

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

### BPOZ-52 · P3 · XZ and LZMA-alone encoding and decoding are missing

- **Area:** XSH campaign M2
- **Where:** xsh@88c37ad:crates/xsh-archive/src/compression.rs; xsh@88c37ad:tests/xsh/stdlib/compression.xsh; pedronaugusto/warp@3e4b013:src
- **Problem:** XSH encodes and decodes XZ (levels 0-9, multiple blocks, filter chains, concatenated members, bounded workspace) and LZMA-alone. libs/compress has neither.
- **Recommendation:** Import warp's XZ and LZMA code into libs/compress with source and a fixture subset under the donor fixture budget. Reject unknown checks in every member and bound total workspace, not only the dictionary. Acceptance: warp's liblzma and 7-Zip fixtures pass; xz decodes every level's output; ported cases pass; an unknown-check member fails.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-53 · P3 · bzip2 encoding and decoding are missing

- **Area:** XSH campaign M2
- **Where:** xsh@88c37ad:crates/xsh-archive/src/compression.rs; pmarreck/bzip2z@ba7990d:src
- **Problem:** XSH encodes and decodes bzip2 at levels 1-9 with concatenated streams. libs/compress has no bzip2.
- **Recommendation:** Import bzip2z's single-threaded core into libs/compress without its CLI, progress or threading code, migrated to Zig 0.17.1. Acceptance: reference bzip2 round trips in both directions at every level; concatenated and randomized-block fixtures decode; ported cases pass.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-54 · P3 · TAR and ZIP readers and writers are missing

- **Area:** XSH campaign M2
- **Where:** xsh@88c37ad:crates/xsh-archive/src/tar_reader.rs; xsh@88c37ad:crates/xsh-archive/src/zip_reader.rs; xsh@88c37ad:crates/xsh-archive/src/create.rs; xsh@88c37ad:crates/xsh-archive/src/archive.rs; pedronaugusto/hold@a54a7a0:src
- **Problem:** XSH reads and creates TAR with GNU long names, PAX and raw-byte paths, and reads ZIP with STORE and DEFLATE from seekable input.
- **Recommendation:** Create libs/archive from hold's low-level TAR reader and writer and ZIP reader, without its extractor. Acceptance: hold's fixtures pass; GNU and bsdtar archives with long names and PAX records list identically to XSH's oracle output; ported archive listing cases pass.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-55 · P3 · CPIO newc and CRC-newc reading with payload validation is missing

- **Area:** XSH campaign M2
- **Where:** xsh@88c37ad:crates/xsh-archive/src/cpio_reader.rs; pedronaugusto/preflight@a496f99:src/vm/cpio.zig
- **Problem:** XSH reads newc and CRC-newc and creates newc. The donor is whole-buffer, newc-only and misses the filename NUL and size-field checks; no candidate validates CRC-newc payloads.
- **Recommendation:** Add CPIO to libs/archive seeded from preflight: streaming input, CRC-newc payload checksum validation, metadata, and the missing header checks. Acceptance: GNU cpio archives in both formats round trip; a corrupted CRC payload fails; ported cases pass.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-56 · P3 · Verified, budgeted, rooted archive extraction is missing

- **Area:** XSH campaign M2
- **Where:** xsh@88c37ad:crates/xsh-archive/src/extract.rs; xsh@88c37ad:crates/xsh-archive/src/budget.rs; xsh@88c37ad:tests/xsh/stdlib/archive.xsh
- **Problem:** XSH extracts into private staging and publishes only after the archive and its outer decoder both validate, under entry, output and index budgets, with cancellation. hold's extractor publishes before validation finishes.
- **Recommendation:** Add extraction to libs/archive on libs/rootfs staging and publication. Acceptance: a corrupt final TAR trailer and a bad outer gzip checksum each leave the destination unchanged; every budget fails closed; cancellation at every fault site leaves no published entries; ported archive cases pass.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-57 · P3 · Codecs lack independent differential fuzzing

- **Area:** XSH campaign M2
- **Where:** squeek502/zig-std-lib-fuzzing@5d75ea8; libs/compress
- **Problem:** Round trips through this repository cannot catch a decoder that agrees with its own encoder but not with reference implementations.
- **Recommendation:** Port the DEFLATE-versus-puff and zstd-versus-reference harnesses, and add XZ and bzip2 harnesses against liblzma and libbz2, as named fuzz lanes with resource limits. Acceptance: each lane runs a budgeted mutation campaign and reports seeds, and a planted decoder bug is caught.
- **Fix with:** none
- **Effort:** M

### BPOZ-58 · P3 · The M2 gate consumer does not exist

- **Area:** XSH campaign M2
- **Where:** tests/gates/; scripts/gate.sh
- **Problem:** M2 is done only when a standalone consumer exercises decompression, listing and verified extraction together from exported packages.
- **Recommendation:** Write tests/gates/M2/unpacker: decompress gzip, zstd, xz and bzip2 archives, list them, and extract with budgets into a rooted destination, including corrupt-trailer and cancellation cases. Acceptance: scripts/gate.sh M2 passes fresh and relocated on macOS arm64 and in the Linux Docker lane.
- **Fix with:** none
- **Effort:** L

### BPOZ-59 · P3 · libs/tls has no TLS 1.2 client

- **Area:** XSH campaign M3
- **Where:** libs/tls/PRODUCTION_READINESS.md:48; libs/tls/src/server_hello.zig:612; xsh@88c37ad:tests/runtime/modules.rs; ianic/tls.zig@bd22bcb; lalinsky/ztls@4acfdd9
- **Problem:** XSH requires TLS 1.2 and 1.3. libs/tls rejects TLS 1.2 by design.
- **Recommendation:** Add a client-only TLS 1.2 path to libs/tls on the native backend: ECDHE, AEAD suites, extended master secret required, no renegotiation, no RSA key exchange. Use ianic/tls.zig as the reference and port ztls's interop, BoGo and TLSfuzzer harness. Update PRODUCTION_READINESS.md. Acceptance: interop with a TLS 1.2-only server in the Docker lane; downgrade protection still rejects a downgraded 1.3 handshake; renegotiation requests are refused; BoGo and TLSfuzzer client runs record their pass and skip counts.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-60 · P3 · No trust layer implements XSH root loading, SPKI blocking and root-change admission

- **Area:** XSH campaign M3
- **Where:** xsh@88c37ad:crates/xsh-net/src/trust.rs; xsh@88c37ad:docs/SPEC.md; xsh@88c37ad:tests/xsh/stdlib/net_trust.xsh
- **Problem:** XSH loads roots strictly, applies Linux root-selection rules and the Laputa SPKI block policy, snapshots roots and policy, and rejects new admissions after a change while admitted transfers finish.
- **Recommendation:** Create libs/trust above libs/tls for the Linux and portable paths. Acceptance: ported net_trust cases pass; a blocked SPKI is rejected; a root-file change rejects the next admission and lets an in-flight transfer finish.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-61 · P3 · macOS platform certificate verification is missing

- **Area:** XSH campaign M3
- **Where:** xsh@88c37ad:crates/xsh-net/src/trust.rs; pedronaugusto/cloak@cd72aa7:src/services/macos.zig; pedronaugusto/cloak@cd72aa7:src/services/Job.zig
- **Problem:** XSH verifies chains with macOS SecTrust. Cloak has the binding and a job model that survives abandonment.
- **Recommendation:** Add a macOS backend to libs/trust from cloak's SecTrust service and job lifetime model. The caller owns the deadline and abandonment. Preserve XSH's behavior exactly: no SPKI blocking of native anchors the peer omitted, and no policy changes from cloak's extra portable checks. Acceptance: ported net_trust cases pass on macOS; an abandoned job is reaped without touching freed memory under a sanitizer build.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-62 · P3 · h2 multiplexing does not run over TLS

- **Area:** XSH campaign M3
- **Where:** libs/http/src/h2/client/mux.zig:17-20; libs/http/src/h2/client/connection.zig; libs/http/src/h2/client/driver.zig; xsh@88c37ad:tests/runtime/modules.rs
- **Problem:** h2.client.mux requires concurrent transport access, which the TLS socket client forbids, so multiplexed HTTPS does not exist.
- **Recommendation:** Drive h2.client.Connection and Driver from one zio task that owns the TLS connection, and give requests stream handles. Acceptance: twenty concurrent streams on one TLS connection complete; cancelling one leaves siblings and the connection usable; flow control stalls one reader without stalling others.
- **Fix with:** architect
- **Effort:** L

### BPOZ-63 · P3 · HTTP clients have no origin connection pool

- **Area:** XSH campaign M3
- **Where:** libs/http/src/client/dispatch.zig; libs/http/README.md (Not implemented)
- **Problem:** client.Client keeps one connection. XSH reuses connections per origin across concurrent operations.
- **Recommendation:** Add an origin pool over the h1 client and the TLS h2 driver with bounded idle and active counts. Acceptance: sequential and concurrent requests to one origin reuse connections; a connection that fails is evicted and the retry policy matches XSH.
- **Fix with:** none
- **Effort:** M

### BPOZ-64 · P3 · Network operations lack XSH's phase deadlines, admission bounds and single terminal completion

- **Area:** XSH campaign M3
- **Where:** xsh@88c37ad:crates/xsh-net/src/runtime.rs; xsh@88c37ad:src/runtime/eval/net_job.rs; xsh@88c37ad:crates/xsh-net/src/lib.rs; libs/http/src/client/plain.zig; LilithSemi/zurl@05e334d:lib/zurl-net/bounded.zig
- **Problem:** XSH bounds active and pending operations, applies deadlines from admission through DNS, connect, handshake and transfer, cancels in every phase and completes each operation exactly once. The plain connector does not pass a DNS deadline.
- **Recommendation:** Add a bounded network runtime to libs/http on zio with per-phase deadlines, including DNS, and closing of connections that complete after cancellation. Acceptance: a deadline in each phase completes the operation exactly once with the right error; cleanup releases timers, descriptors, buffers and temporary files (checked by counters); shakedown cancellation at every site leaks nothing.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-65 · P3 · Explicit DNS A and AAAA queries are missing

- **Area:** XSH campaign M3
- **Where:** xsh@88c37ad:crates/xsh-net/src/lib.rs; xsh@88c37ad:src/modules/dns.rs; xsh@88c37ad:tests/xsh/stdlib/dns.xsh
- **Problem:** XSH issues explicit UDP A and AAAA queries in addition to host resolution.
- **Recommendation:** Add a bounded UDP stub resolver for A and AAAA with deadlines to libs/http or a libs/dns package. Acceptance: ported dns cases pass against a loopback DNS fixture server, including truncation and timeout.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-66 · P3 · The M3 gate consumer does not exist

- **Area:** XSH campaign M3
- **Where:** tests/gates/; scripts/gate.sh
- **Problem:** M3 is done only when a standalone consumer exercises pooled HTTPS over h2 with cancellation, verification and extraction from exported packages.
- **Recommendation:** Write tests/gates/M3/downloader against local TLS 1.2 and TLS 1.3 servers: pooled h2 downloads with one cancelled stream, hash verification, decompression and verified extraction. Acceptance: scripts/gate.sh M3 passes fresh and relocated on macOS arm64 and in the Linux Docker lane.
- **Fix with:** none
- **Effort:** L

### BPOZ-67 · P3 · No native SSH transport enforces XSH's protocol policy

- **Area:** XSH campaign M4
- **Where:** xsh@88c37ad:docs/ssh.md; xsh@88c37ad:src/modules/ssh.rs; xsh@88c37ad:crates/oxish-client; cataggar/sshz@fd8b352:src/client_session.zig
- **Problem:** XSH requires hybrid ML-KEM-768 and X25519 or X25519 key exchange, Ed25519 host keys, AES-GCM and ChaCha20-Poly1305, mandatory strict key exchange, rekey thresholds and host-key verification again at rekey. sshz accepts non-strict peers and links C zlib unconditionally.
- **Recommendation:** Create libs/ssh from sshz restricted to XSH's algorithms, make strict key exchange mandatory, re-verify host keys at rekey and remove the zlib link. Acceptance: a non-strict peer is refused; rekey at the threshold re-checks the host key; the build links no C library; the OpenSSH peer lane passes.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-68 · P3 · SSH local-agent signing and OpenSSH key parsing are missing

- **Area:** XSH campaign M4
- **Where:** xsh@88c37ad:docs/ssh.md; LilithSemi/zurl@05e334d:lib/zurl-ssh/agent.zig; LilithSemi/zurl@05e334d:lib/zurl-ssh/signer.zig; LilithSemi/zurl@05e334d:lib/zurl-ssh/AgentClient.zig; LilithSemi/zurl@05e334d:lib/zurl-ssh/privatekey.zig
- **Problem:** XSH authenticates with an explicit unencrypted OpenSSH Ed25519 key or by asking an explicit agent socket to sign with an explicit identity. sshz only signs with keys it loads.
- **Recommendation:** Add zurl's agent codec, signer interface and private-key parser to libs/ssh. Select only the requested identity, carry one deadline across connect and exchange, and enforce key-file permissions at the file-admission boundary. Acceptance: authentication through ssh-agent with two loaded keys uses the requested one; malformed agent replies fail; a group-readable key file is rejected.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-69 · P3 · known_hosts matching does not follow XSH's strict rules

- **Area:** XSH campaign M4
- **Where:** xsh@88c37ad:docs/ssh.md; LilithSemi/zurl@05e334d:lib/zurl-ssh/knownhosts.zig
- **Problem:** XSH trusts by explicit fingerprint or known_hosts with wildcard, negation, port and @revoked rules, rejects hashed and certificate-authority entries and never trusts on first use.
- **Recommendation:** Add zurl's known_hosts parser and matcher to libs/ssh with XSH's record admission. Acceptance: ported cases cover wildcard, negation, nondefault port and revocation precedence, and hashed and @cert-authority lines are rejected.
- **Fix with:** reference-parity
- **Effort:** M

### BPOZ-70 · P3 · SSH command execution lacks XSH's submission, poisoning and cancellation semantics

- **Area:** XSH campaign M4
- **Where:** xsh@88c37ad:docs/ssh.md; xsh@88c37ad:tests/xsh/ssh-exec.xsh; xsh@88c37ad:tests/xsh/ssh-session.xsh; xsh@88c37ad:tests/xsh/ssh-connect.xsh
- **Problem:** XSH runs one command per session over reusable connections, distinguishes not-submitted from submitted, never replays, poisons uncertain sessions, sends remote termination on cancel with bounded cleanup and bounds captures. sshz's exec flow is automatic and singular.
- **Recommendation:** Add a per-channel exec API to libs/ssh with submission state, poisoning, remote TERM on cancellation, bounded cleanup, duplex I/O with window backpressure and bounded capture. Acceptance: a connection dropped right after submission reports submitted and poisons the session; a cancelled command sends a signal request; ported ssh cases pass.
- **Fix with:** reference-parity
- **Effort:** L

### BPOZ-71 · P3 · No SSH interoperability lane runs against real peers

- **Area:** XSH campaign M4
- **Where:** libs/ssh; scripts/verify.sh
- **Problem:** SSH behavior must be proven against pinned OpenSSH and Dropbear servers and malformed peers, not only in-memory tests.
- **Recommendation:** Add a Docker lane that starts pinned OpenSSH and Dropbear servers and a malformed-peer fixture server, and runs libs/ssh interop tests. Acceptance: the lane passes on macOS arm64 through Docker, and a malformed KEXINIT fixture is rejected.
- **Fix with:** none
- **Effort:** M

### BPOZ-72 · P3 · The M4 gate consumer does not exist

- **Area:** XSH campaign M4
- **Where:** tests/gates/; scripts/gate.sh
- **Problem:** M4 is done only when a standalone remote runner exercises strict host checks, authentication, rekey, flow-control stalls and uncertain execution from exported packages.
- **Recommendation:** Write tests/gates/M4/remote-runner against the pinned OpenSSH container. Acceptance: scripts/gate.sh M4 passes fresh and relocated.
- **Fix with:** none
- **Effort:** L


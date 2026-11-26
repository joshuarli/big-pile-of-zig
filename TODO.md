Prefix: BPOZ
Next: 84

`baskingspot/bs` stays out of scope; no experimental compiler lane is planned.

### BPOZ-73 · P1 · Qualification claims overstate what gates prove; contract-case mapping and negative controls are missing

- **Area:** XSH foundation repair
- **Where:** docs/roadmap.md; docs/testing.md; scripts/verify.sh; tests/xsh-contract/pilot_test.zig; scripts/gate.sh; .github/workflows
- **Problem:** Reviewed revision 4626b36e marks M0-M4 done, but implementation presence, contract behavior, independent interoperability, native platform qualification and production approval are conflated. The root test-xsh-contract lane is a pilot; some recorded cases compare a fixed not-run string; capability-limited tests can print not-run and return success; verify has no negative controls proving a broken required behavior fails the gate; GitHub has zero Actions runs and no active workflow.
- **Recommendation:** Authoritative docs mapping each required contract case to its implementation-driving runner, supported target and required capabilities. Report fixture validation separately from behavior execution. Missing capability produces a real skip/unavailable outcome; a required readiness profile fails if coverage is unavailable. Make aggregate invoke the real contract runners, fail on required cases with no runner or no execution, and add narrow negative controls where a deliberately broken required behavior makes the gate fail. Fix verify accounting so executed work is counted from real runner output; keep unrelated existing failures visible. Add active root automation retaining structured results tied to the exact revision and compiler identity. Do not close on manually printed PASS messages.
- **Fix with:** architect
- **Effort:** L

### BPOZ-74 · P1 · Linux rooted-filesystem confinement uses the wrong RESOLVE_BENEATH ABI value

- **Area:** XSH foundation repair
- **Where:** libs/rootfs/src/confine.zig; libs/rootfs/tests; libs/walk/tests/xsh_contract.zig
- **Problem:** resolve_beneath is defined as 0x01, but Linux RESOLVE_BENEATH is 0x08 and 0x01 is RESOLVE_NO_XDEV. An executed probe read a canary outside the designated root through an ordinary symlink, so the documented boundary is not enforced.
- **Recommendation:** Correct the ABI mapping from maintained platform definitions and audit neighboring platform constants. Add regressions for allowed symlinks that stay inside the root and rejected paths whose symlink resolution leaves it. Cover read, write, create and metadata operations, and preserve permission to follow confined symlinks. Regressions must fail against 4626b36e and pass on native Linux.
- **Fix with:** code
- **Effort:** M

### BPOZ-75 · P1 · Process deadline does not bound the full exchange and error paths leak worker ownership

- **Area:** XSH foundation repair
- **Where:** libs/process/src/root.zig; libs/process/tests; tests/gates/M1
- **Problem:** collect starts a blocking stdin writer thread, checks the timeout while gathering output, then unconditionally joins the writer: a 100 ms timeout with a child that never reads stdin returned after about 2.03 s. Paths after worker creation return without a join while the worker holds a pointer to stack state. M1's process-group and same-child reaper-race claims are not forced by the current schedules.
- **Recommendation:** Every completion path must settle writer, readers, descriptors, child status and cancellation within a documented cleanup policy. Cover a non-reading child, early pipe closure, concurrent stdout/stderr, cancellation during blocked input, and allocation/setup failure after worker creation; verify descriptor, task and status-owner cleanup. Force actual shared process groups and overlapping same-child ownership races in M1 rather than independent waits on different children.
- **Fix with:** code
- **Effort:** L

### BPOZ-76 · P1 · Public Linux netlink entrypoints do not compile and message decoding is unsafe

- **Area:** XSH foundation repair
- **Where:** libs/sys/src/linux/netlink.zig; libs/sys/tests
- **Problem:** A consumer calling genericFamilyId does not compile: WOULDBLOCK is not a Linux errno and encodeHeader can return errors outside Socket.request's declared error set. Zig lazy analysis let parser tests pass while the callable API stayed uncompilable. Payloads reference a stack-local buffer, collection stops at the first datagram, truncation is undetected, routeRequest ignores its timeout, generic-netlink attributes are decoded before skipping the header, and aligned multi-message datagrams are rejected with InvalidLength.
- **Recommendation:** Instantiate and compile supported live entrypoints with the bundled compiler. Fix the errno case and error set, payload ownership, aligned decoding, multipart collection through NLMSG_DONE, sequence/peer validation, truncation, effective deadlines and generic-netlink header handling. Run read-only nlctrl and RTM_GETLINK tests on a capable host; treat PermissionDenied as unavailable, not a protocol result. Extend coverage to syscall wrappers by calling their function bodies, not enumerating declarations.
- **Fix with:** code
- **Effort:** L

### BPOZ-77 · P1 · Network runtime retains every completed operation and quiesce is not truthful

- **Area:** XSH foundation repair
- **Where:** libs/net/src/runtime.zig; libs/net/tests
- **Problem:** submit allocates an operation and finish only releases admission counters: after 1000 sequential jobs with max_active=1 and max_pending=0, 1000 operations (160 bytes each plus map storage) remain until deinit. quiesce silently returns after a fixed polling interval instead of establishing cleanup.
- **Recommendation:** Define safe handle retirement and bounded completed-result ownership; reclaim only after work, timers, callbacks and races drain, while preserving repeated waits for handles whose ownership is still valid. Make quiesce establish cleanup or return an explicit incomplete/timeout result. Test many sequential operations with low active/pending limits so storage tracks live or deliberately retained ownership, not total history.
- **Fix with:** code
- **Effort:** M

### BPOZ-79 · P1 · TLS 1.2 ChaCha20-Poly1305 uses the wrong nonce construction and protected records are parsed before authentication

- **Area:** XSH foundation repair
- **Where:** libs/tls/src/tls12/suite.zig; libs/tls/src/tls12/Client.zig; libs/tls/conformance/src/tlsfuzzer_client.py; libs/tls/PRODUCTION_READINESS.md
- **Problem:** The TLS 1.2 ChaCha implementation uses a four-byte fixed IV, an eight-byte explicit per-record nonce and a matching key block; RFC 7905 requires a 12-byte fixed IV XORed with the padded record sequence number and no explicit nonce. The TLSfuzzer ChaCha case is skipped on a false rationale that blames tlslite-ng, and the readiness document states the RFC requires the implemented construction. After encryption becomes active, alerts and handshake records are still interpreted before authentication and decryption, and affected key-schedule paths omit secret wiping.
- **Recommendation:** Implement RFC 7905 section 2 with suite-specific key-block sizes and nonce construction, remove the incorrect skip, correct the readiness prose, and require passing independent ChaCha interoperability plus a deterministic record-layout regression. Authenticate, decrypt and advance sequence state for every protected record type before semantic dispatch; cover encrypted close_notify, tampered alerts, protected renegotiation refusal and outbound protected alerts, and correct secret wiping. Do not count a conversation that stops before authenticated closure as proof of closure.
- **Fix with:** code
- **Effort:** L

### BPOZ-80 · P1 · SSH strict KEX markers are required on rekey, breaking independent peers

- **Area:** XSH foundation repair
- **Where:** libs/ssh/src/protocol.zig; libs/ssh/src/client_session.zig; tests/gates/M4; docs/consumer-export.md
- **Problem:** Negotiation requires strict-KEX markers on every exchange and is reused during rekey. Strict KEX is admitted initially and remains active for the connection; subsequent marker presence or absence must be ignored. OpenSSH removes those markers from its rekey proposal, so an OpenSSH rekey can fail with AlgorithmNegotiationFailed. The M4 gate rekey uses this repository's own client and server, so it cannot detect this.
- **Recommendation:** Admit strict KEX at initial exchange, retain the negotiated state, and ignore subsequent markers. Preserve initial enforcement and force both client- and peer-initiated rekeys against the pinned independent peers while channel traffic continues. Verify host-key binding, sequence resets, cleanup and command certainty; keep same-implementation rekey as supplementary coverage. Resolve the Debug stack overflow in the gate key-parser path and restore supported safety-mode coverage.
- **Fix with:** code
- **Effort:** L

### BPOZ-81 · P1 · Exported production closure is repaired by gates and leaks development dependencies

- **Area:** XSH foundation repair
- **Where:** scripts/export.py; scripts/gate.sh; libs/compress/build.zig; libs/process/build.zig; docs/consumer-export.md
- **Problem:** The compression build graph imports donor/aegis but the exporter omits it, so M2 and M3 copy it from the original snapshot before building: the gate proves a patched package works, not the exported one. libs/process unconditionally resolves testingx and registers acceptance wiring, which M1 cannot detect because M1 supplies testingx. Donor notices may be missing from the exported closure.
- **Recommendation:** Include each package's complete production inputs in the exporter, remove gate-side repairs, remove unconditional development dependency resolution, and audit other packages for the same separation. Use unmodified exports with unrelated and development packages physically absent, deny original-checkout access, use fresh caches and repeat after relocation, exercise paths that require the inputs, and carry every required donor notice into the distribution.
- **Fix with:** code
- **Effort:** M

### BPOZ-83 · P1 · Milestone gates require macOS sandbox-exec with no native Linux equivalent or retained CI evidence

- **Area:** XSH foundation repair
- **Where:** scripts/gate.sh; scripts/verify.sh; scripts/verify-linux-container.sh; docs/testing.md; .github/workflows
- **Problem:** gate.sh requires macOS sandbox-exec, so Linux cannot complete the required lanes. Linux amd64 under Rosetta kills every zig invocation, leaving emulated records with no executed lanes. There is no active workflow and no retained structured evidence tied to the exact integrated revision.
- **Recommendation:** Implement Linux isolation equivalent to the macOS gate properties, preserving local peers while denying external access and original-source reads. Run declared required profiles on native Linux x86_64, Linux arm64 and macOS arm64; identify libc/ABI and kernel/filesystem capabilities; keep emulated, cross-compiled, skipped and native execution distinct. Add active root automation retaining results and logs tied to the revision and compiler identity, ensure test/fuzz process failures propagate, and keep unrelated failures visible rather than removing them from coverage.
- **Fix with:** architect
- **Effort:** L

### BPOZ-11 · P2 · The native crypto backend is not qualified for production, and the root still defaults to host libcrypto

- **Area:** XSH campaign M3
- **Where:** build.zig:5,18; libs/tls/build.zig:48-54,85-121; libs/tls/PRODUCTION_READINESS.md; libs/tls/src/crypto; docs/architecture.md; laputa-systems/graviola@6c51949
- **Problem:** The owner chose the pure-Zig native backend as the only production crypto backend; no libcrypto ships. The root defaults to crypto=.auto and links host libcrypto, and native is marked development-only: no performance measurement, no independent review, no Ed25519 CertificateVerify, and no differential evidence against a reference outside OpenSSL.
- **Recommendation:** Make native the root default and remove libcrypto from every production profile; keep OpenSSL, AWS-LC and BoringSSL only as test-lane oracles. Qualify native with: Wycheproof for every primitive the client uses (X25519, ML-KEM-768 hybrid, P-256, P-384, ECDSA, Ed25519, RSA PKCS#1 and PSS verify, AES-GCM, ChaCha20-Poly1305, HKDF, SHA-2); a differential fuzz lane against laputa-systems/graviola built at the pinned commit; dudect-style timing tests for secret-dependent operations; Ed25519 CertificateVerify; and measured throughput and handshake cost against graviola. Record evidence in PRODUCTION_READINESS.md. Stop point: the production label needs the owner's sign-off once the evidence is recorded.
- **Fix with:** architect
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

### BPOZ-78 · P2 · JSON readSource silently truncates oversized input and the regex adapter diverges from regex-lite

- **Area:** XSH foundation repair
- **Where:** libs/json/src/lines.zig; libs/regex/src; libs/regex/README.md; tests/xsh-contract
- **Problem:** readSource given nullfalse with a four-byte limit returned successful input null instead of reporting the budget violation. The regex adapter documents Unicode class and word-boundary differences from XSH regex-lite and asks callers to restrict patterns, which is not an acceptable compatibility policy.
- **Recommendation:** Reject oversized input instead of returning a valid prefix; regress the reviewed case plus limit-1, exact limit, limit+1, trailing whitespace and meaningful trailing bytes while preserving the documented error distinction. Repair regex-lite character classes and word boundaries in the adapter, add pinned-XSH observations for non-ASCII digits/letters/whitespace, mixed boundaries and case-insensitive behavior, and keep the compatibility policy inside the adapter.
- **Fix with:** code
- **Effort:** M

### BPOZ-82 · P2 · M1 and M3 milestone scenarios do not exercise the contracts their success lines claim

- **Area:** XSH foundation repair
- **Where:** tests/gates/M1/transformer/src/main.zig; tests/gates/M3/downloader/src/main.zig
- **Problem:** M1 reads the entire source into memory and decodes a fixed in-memory string, so streaming and backpressure are not exercised. M3 drains the response body before aborting and issues sequential requests, so cancellation with a surviving sibling is not exercised; DNS results, trust admission and a single absolute deadline are not shown to drive the composed transfer. Some recorded sys cases compare a fixed not-run string.
- **Recommendation:** Make M1 exercise real reader-backed incremental behavior with no consumption at construction, bounded lookahead, first record before EOF, late malformed failure, backpressure and cleanup after early drop. Make M3 feed DNS into the connection, apply trust admission to the actual peer chain, carry one absolute deadline, run overlapping h2 streams and cancel one mid-body while a sibling continues, and verify changed peer identity and partial extraction cleanup. Audit success text against observable assertions and separate disconnected component checks from composed-transfer evidence.
- **Fix with:** code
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


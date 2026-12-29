# BPOZ-305 scalar corridor: bounded correctness accepted, performance held

Actual source `8c45cd114873fde91fbd75b9d3351e15c2c9fd24`, tree `6f01392093251212ee0e1c67042e2b759982c91f`, evaluator blob `69691dd0baed5cc5f7a56ab0fd481fad765e6189`, pinned XSH b29303014216eda9e3ec3625f37d1b89d9003c34. Exact successor driver `6dcee31ac06a86c42250f0ef17070d3212aeb275`, [native run 52543910366 / job 162568511327](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52543910366/job/162568511327) green. The preceding admission-only failure remains recorded in the driver evidence.

| Artifact | ID | ZIP bytes | SHA-256 |
| --- | ---: | ---: | --- |
| Correctness | 18156423969 | 141710 | 53ff6f140c6e258edf504f660c4e0aa7bd1912501539f6221a6a76fd1ce5f79d |
| Candidate product | 18156387644 | 57842453 | 4788c6dac9e925694055174326b58d24ec062b8a0c3869263e2ee70dad77e2f6 |

Both actual ZIPs independently downloaded, exact lengths/SHA checked, all unique members and CRCs verified (456 receipt members and one product member). Inner candidate archive 58,031,252 bytes SHA-256 `7d86d3a3de42dde95956cb6fdaf6927607331de155f55f6c44e793d136a014ea`. Exact source/tree/pin and manifest matched; target native Linux x86_64-musl, x86-64-v3+aes+pclmul+adx, Zig 0.17.1 ReleaseSafe, native_tests=false (same shipping profile as f95 baseline). All three actual candidate ELF64 machine 62, no PT_INTERP, exact recorded bytes/digests independently verified:

- zxsh 79,119,064 bytes, SHA-256 `ea64efb89961b3d98c944eccf533f36ec6ba6cc5a490c72f74fad8fd80bd4536`
- zxsht 94,410,432 bytes, SHA-256 `c4fd835443fb569540175aaec4183a83b00fee274bf4a0ce7e19ca58af5808d7`
- helper 4,720,560 bytes, SHA-256 `ac7ec065e5046a6dbd5a58d48dec945f5f6a4060594f67b8cc549d3847ac91c4`

Actual same-profile f95 baseline artifact 18150893484, inner SHA `635a23e4bd7f023c34ad050e6828c115ad929490900019ec2463cc0a378ecf92`; zxsh `ce326ec9f4feeb1425f9f288e8f6fb1a49a547516cb103e7026897e0ded7652b`. Fixed OCI SHA `b95d844cc19c1534c80a0ee1908537fca29b9f972cf1dce8d36491669491d80f`, native amd64.

## Independent raw behavior verification

Focused pinned unit gate exit 0, 20/20 build steps, **4/4 tests**. Bounded **48/48** correctness comparisons: independently read all 43 ordinary raw paired stdout/stderr/status receipts; verified all script SHA and reconstructed stdin SHA per arm, with 39 exact original source/archive input identities. New witness checks: integer overflow exits 3 with ordinary cleanup and diagnostic (not a fast-path error); typed Result payload produces boom at exit 0; all 256 byte values sum 32640 and empty input yields 0. 13 observed prepared IR profiles have identical function/instruction counts and cache disabled (byte-at 43, byte iteration 28, range-sum 29, nested scopes 66, worker 50). Both coverage outcomes have identical raw bytes and expected positive/negative admission, trace ten actual events equivalent with exact two timing fields normalized only, external TERM after readiness returns 3/no hook and 0/hook, exact stdout/stderr. Previous real worker, deadline, owned root, tempdir, error/return/defer/stream and signal-hook controls preserved. This is scoped correctness, not full native qualification.

## Actual compiled structural attribution (no timing)

Verified object DWARF and disassembly directly from the two immutable binaries. The source-retaining scalar corridor is **inlined into the same oversized dispatcher**; no reduction in its stack-frame reserve.

| Metric (ELF) | f95 baseline | corridor |
| --- | ---: | ---: |
| eval.Machine.runInstructions .text bytes | 154938 (0x25d3a) | 156073 (0x261a9) |
| dispatcher stack reserve (mov immediate before probe) | 84184 (0x148d8) | 84184 (0x148d8) |
| __zig_probe_stack called | yes | yes |
| eval.Machine.driveLocal .text bytes | 68981 (0x10d75) | 68981 |

The baseline actual `__zig_probe_stack` subtracts 4 KiB and touches each page, then residual page, so this reserve means 21 page touches per dispatcher entry. The actual call site in driveLocal is 0x1921d8d; `.scope_leave` returns a Step to the ordinary unwind per iteration. Earlier native diagnostic measured one scope_leave per directly iterated byte; f95 lowerer blob `65212b11f63c165c96d4bf8209ec7c1148a84a62` equals that exact old driver and observed current profile counts agree. For 262144 byte iterations, there are at least 5,505,024 calculated probe touches from loop reentry rather than observed CPU time or an allocation count. Baseline DWARF Slot 56B, Inst 24B; 1,089 direct frame-relative debug variable/parameter entries (not unique stack allocations), 625 associated with inlined generic store and 91 with fail; cold `.any_require` holds a 16,464B SchemaPath local. This corroborates a hot/cold dispatch architecture seam rather than per-byte boxing. Original code and scope semantics stay intact; a separate experiment can keep cold bodies out of hot reentry, preserving the full unwinder and per-boundary signal polling. No causal performance benefit is inferred from code size or probe counts.

## Hold / resumption

No timing was run. No parity ratchet, native fixture, canonical pin, main or production release changed. Preserve these exact standalone candidate products for later quiet dedicated matched-product measurements versus f95; only after independently validated correctness. A further hot/cold experiment must isolate its effect against this exact candidate, not mix prior noise-held alternatives. Require same release profile, exact unchanged behavior, object-level hot frame/no probe and explicit cold symbol; only then separately qualify on an authorized quiet native host with fixed A/B/A/A order and existing drift/robustness admission, no retries or filtering. No production promotion authorized.

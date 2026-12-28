# BPOZ-182: bounded incremental development investigation

Main source inspected: `7abd9d1b394a548e29559d563f3f44bd406c757c`. Compiler lock: owned Zig 0.17.1, producer `laputa-systems/zig-build@9572e4f3f4438a9abb2a97fb33c78e8488ad1e25`, upstream Zig source `be248cc1fdc3cc654f9ec8ba68514bcb93b204fe` (producer sources.lock.json). This is not a qualification or release configuration change.

## Source findings

| Exact pinned source | Consequence |
|---|---|
| Zig [Compilation/Config.zig:320–376](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/src/Compilation/Config.zig#L320-L376), [target.zig:307–335](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/src/target.zig#L307-L335) | Debug defaults to self-hosted x86-64 ELF; optimized modes default to LLVM. ZXSH's app build leaves `use_llvm` unspecified, so a forced self-hosted switch is not a new Debug acceleration. Do not change release optimization/backend or pretend arm64/macOS have the same default. |
| Zig [Build/Step/Compile.zig:238–242](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/lib/std/Build/Step/Compile.zig#L238-L242), [Maker/Step/Compile.zig:46–55](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/lib/compiler/Maker/Step/Compile.zig#L46-L55), [Maker/Step.zig:479–603](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/lib/compiler/Maker/Step.zig#L479-L603) | `-fincremental` is a real compiler option. Maker retains the same compiler subprocess only when incremental is enabled **and** watch/web mode is active. Ordinary builds send update and exit, so do not claim process reuse or faster edits from the flag alone. |
| Zig [main.zig:3810–3852](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/src/main.zig#L3810-L3852), [main.zig:4385–4388](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/src/main.zig#L4385-L4388), [main.zig:4439–4477](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/src/main.zig#L4439-L4477) | The normal direct command calls saveState; server-mode exit returns without this call. A cross-invocation incremental performance claim would require an independent persisted-state witness, not just the cache directory appearing. |
| Zig [Compilation.zig:1356–1387](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/src/Compilation.zig#L1356-L1387), [2280–2337](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/src/Compilation.zig#L2280-L2337), [2884–2898](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/src/Compilation.zig#L2884-L2898) | Incremental cache namespace omits source contents, and artifacts mutate in-place. Critically, after prelink the compiler deliberately skips C-object updates (upstream issue 32081). It is unsafe to assume C/header/assembly/toolchain or worktree-switch invalidation. Whole-cache qualification remains the baseline. |
| Zig [Maker/Watch.zig:145–155](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/lib/compiler/Maker/Watch.zig#L145-L155), [211–256](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/lib/compiler/Maker/Watch.zig#L211-L256) | Linux watch relies on name-to-handle and fanotify FID/name flags; a kernel, filesystem or sandbox can refuse this. The development probe must refuse naturally, not request elevated privileges. |

The owned producer's [0009 cache isolation](https://github.com/laputa-systems/zig-build/blob/9572e4f3f4438a9abb2a97fb33c78e8488ad1e25/patches/0009-isolate-owned-compiler-caches.patch) and [0015 explicit incremental cache paths](https://github.com/laputa-systems/zig-build/blob/9572e4f3f4438a9abb2a97fb33c78e8488ad1e25/patches/0015-preserve-explicit-incremental-cache-paths.patch) bind normal caches/ZIR to owned build ID/backend and preserve explicit cache paths. They do not change the above server lifetime or C-object update rule.

ZXSH's actual dependency graph imports C sqlite3, datetime long_double.c and five musl POSIX regex C translation units, all with headers; the existing stable-slot helper deliberately handles their source directories. Fastmem can link LLVM-built dispatch-level objects (libs/fastmem/build.zig), and its exportSymbols refuses the self-hosted backend. stdx's Debug qualification explicitly uses LLVM to exercise vector kernels (libs/stdx/build.zig). Therefore a global forced self-hosted or incremental override is not a drop-in substitute for the current product and gates.

## Native attempt and next evidence

2026-12-28 UTC, isolated native Linux x86-64 ext4 temporary worktree, exact owned compiler SHA-256 `54e29a48fdfb0bc37d4252742b8a9d21112e9f7a1e578236dd321a022e6a5a35`, build ID `6e1bcb43d29b52e8fa04e9c10801c5f807f45ea68e8ef81640c5e184bed50c49`, provenance digest `38cccb5e16e77486df128c0864a6cb912aad679c48ef5ef9acf0fdd05fc045e5`. The pinned launcher verified the complete payload; the exact fixture source was `bc73d78e3b290a918ad599bb263bf8290e999a55`. The Linux preflight succeeded: mount ID 219, eight-byte file handle, successful fanotify mark. Thus this particular environment admitted the required watcher syscalls, but the first ordinary cold build with entirely new launcher/bootstrap and ordinary caches timed out at 120 s, without a build summary or ordinary cache/install directory. Observation rows and ordinary build log were both zero bytes. The harness stopped and released the build slot; actual persistent Watch, mutations and timing were **not reached**. Input receipt digest `ba0c183f59074bcf043f8a9d32ebd79df2bc9498424441240df20504c1fb545f`; empty log/observations SHA-256 `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`. An intermediate disk observation showed ~46 MiB of launcher bootstrap cache, suggesting cold compiler tooling may be involved, but no root cause was measured. The next isolated trial allows up to 300 s for the first invocation of each mode (a separate cold compiler-bootstrap observation took 211 s), keeps all later edits/ordinary invocations at 120 s, and can run the already verified native compiler directly by exact digest, without repeated launcher hashing. The outer compiler metadata cache and both mode-local/global caches are fresh and isolated; the latter may contain independent verified copies of the failed-before-configuration compiler-tool-only seed. The optional cache-root may be on a different filesystem to relieve workspace disk pressure; both modes use it equally and source stays on the intended worktree filesystem. Do not infer an incremental failure or performance result from this attempt.

Second attempt (2026-12-28 UTC, `5ab1606606a2104f0bd08f6a122f9bb4b3299896`): same verified direct compiler and native preflight passed; the cold compiler-tool bootstrap completed within the 300-second bound. The initial ordinary command then exited 1 with exactly `info: to access the help menu: zig build -h` and `error: unrecognized argument: --global-cache-dir` (93-byte log SHA-256 `014287bf04a5bde09d39f0a1f7eabacb043a9290bfed187de68f271c25229f5c`; input receipt `f20670f18bfbcf599271e0952f6f6d82bdba26e2345e8528d7d86011cd589b5e`; zero observation rows). This was the probe's own CLI error, not a compiler or Watch limitation. The pinned Maker takes the global cache via its initial `--global-cache=` context from the compiler; its user build parser accepts `--cache-dir` and `-fincremental`, but has no `--global-cache-dir` option ([Maker.zig:212–224](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/lib/compiler/Maker.zig#L212-L224), [361–362](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/lib/compiler/Maker.zig#L361-L362), [1171–1172](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/lib/compiler/Maker.zig#L1171-L1172) forward the flag to child configurer, a distinct CLI). The fixture now supplies separate `ZIG_GLOBAL_CACHE_DIR` environments to the two runs. The failed-before-configuration private bootstrap held only Maker and compiler_rt object artifacts, no app binary or unfinished temporary files; its sorted relative-path/file digest was `f7e03582a66af7fbd5f8a5ae5c56c5cdb50d1be094ba57fdb4c75da0d66cc51e`. The final bounded retry may copy that verified compiler-tool-only seed into both distinct new global caches; no original cache mutation or shared app artifacts. The fixture rejects symlinks, noncompiler output objects, nonempty temporary storage and digest mismatches. Watch remains unqualified until actual output and persistent-process evidence exists.

## Final bounded result: Watch install route rejected

2026-12-28 UTC, exact corrected probe `03fa75241ebcf9bd1d130c227d736c7f23cb858f`. Same native compiler, same ext4 source tree and same private compiler-tool seed digest; independent ordinary/watch caches on private tmpfs. Watch preflight passed again (mount219/handle8). No configuration changes to ZXSH or CI.

| Mode | Value | Result | Observed wall seconds | Executable SHA-256 |
|---|---|---|---:|---|
| ordinary | alpha | exact | 17.779 | `1ce5102659b86de15bc3bf6321a4cb58c919ee7bf9d14ec33b7541dfc0e8430c` |
| ordinary | bravo | exact | 1.372 | `6d28286cb4082dc1bff7f6579d1c108a9537962c1e4f39845d74c7aa7ed0e62a` |
| ordinary | gamma | exact | 0.871 | `08212fdcef6e62222c6592c899e660635bcdd3684bf05ab21f446d285d8718e6` |
| ordinary | malformed | refused (1) | 0.168 | not accepted |
| ordinary | alpha restored | exact | 0.869 | `4860cd823f5a58f47a3ae5f67fe62e00f57bd790855b3259339b39248194521a` |
| watch | alpha | exact | 15.817 | `4dc1e2af5dc4905fb5fc737d8ad7e9991b6340bd8f77fc58ec23825790283d6c` |
| watch | bravo | **stale installed executable, refused by probe** | not accepted | same installed SHA as alpha |

The second Watch update logs a fresh successful compile step (`165ms`) and reports `install watch-probe cached` and 3/3 steps succeeded. But with exact source `pub const text = "bravo\\n";\n` (SHA-256 `ba06c0134a614ad2ceaaf837391f6e52b2b47cae8fb95ee59f817d342924828a`), the installed binary still runs with exit 0 and stdout `616c7068610a` (`alpha\\n`). Independent post-failure inspection, without another build, ran the actual emitted cached binary (`watch-local/<owned-build-id>/o/81e35737f737cb3f55d5ad4a2dd2c95b/watch-probe`, SHA-256 `699c4199ca3a36e3138464fddbe1c465ecf15cdaf79a382f70293295ea3e0369`): it exits 0 with stdout `627261766f0a` (`bravo\\n`). Both binaries have size 28,151,808, mode 0755 and identical mtime `2026-12-28T05:11:47.534082072Z`, despite different content. Thus the compiler actually updated the emitted code; the normal install path returned stale output. The pinned [InstallArtifact.zig:53–55](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/lib/compiler/Maker/Step/InstallArtifact.zig#L53-L55) uses [Maker.installPath:3963–3969](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/lib/compiler/Maker.zig#L3963-L3969), which uses [Io.Dir.updateFile:697–715](https://github.com/ziglang/zig/blob/be248cc1fdc3cc654f9ec8ba68514bcb93b204fe/lib/std/Io/Dir.zig#L697-L715); identical size, mtime and permissions legitimately trigger its freshness shortcut, but those metadata are insufficient for this incremental mutation. Why mtime remained unchanged is not established here.

Raw receipt hashes: inputs `4536dc074183b8db0ae7d61575208acd3a44cc928e57acc328c2d73b3de4992e`; observations JSONL `bfc936e28de2a6fdf6a5b10a0b8ab95d248d19a4f1c5b2fc2168c79fe0608265`; watch.log `372de9736ced861b01c79058e2ee6ac4ec88f4d30c128c46cad2fe0c21ff13db`. Ordinary logs 0–4 respectively: `92c991c06317daed52ea3b21133698b05156c8f9c5388c2243e531f0de95a67e`, `41e2fc769f1fd20d79e38ff6d461cc099d4229f24275bef98f73aea8fe7c3662`, `46e067008ae48cf9117480a080172bf2efd25ecf184bcbcad72aa76d87646a56`, `1ec8eb785b45ca3624b67a9b39883f5fc61e7e907e2e795835d40910415720cc`, `885ea4b447b29cc96ec2d10a4abeb5926bb9707f546fa78c44993da0b9f56902`. The first Watch child-process snapshot was empty; so process-reuse assertion was not reached, and no speedup is claimed. The fixture stopped on the first stale result, did not try further Watch edits, and released the slot.

**Disposition:** reject the normal `-fincremental --watch` install-based development route for the current pinned Zig. This is not a compiler codegen failure or proof that all Watch uses are defective. No workaround, no production or qualification change, and no additional rerun. Keep the stable whole-cache focused/app/package development helper. Re-evaluate only after a pinned compiler version fixes this installation invalidation and passes the exact probe. The measured stable-slot helper and this explicit incremental evaluation can resolve BPOZ-182 without an unsafe alternate mode.

Historical bounded fixture command, retained to reproduce the negative result:

```sh
python3 -I scripts/test-zig-incremental-watch.py \
  --zig "$VERIFIED_OWNED_COMPILER" --compiler-sha256 "$VERIFIED_OWNED_COMPILER_SHA256" \
  --cache-root "<new private scratch cache directory>" \
  --output "$PWD/.work/tmp/incremental-watch-probe" --isolated
```

Use the direct executable and SHA-256 from an already verified owned toolchain payload, or its pinned launcher with the actual compiler checksum, not the launcher checksum. The first invocation of each mode has a 300-second bootstrap bound; subsequent edits and ordinary invocations are limited to 120 seconds. The probe checks version, owned build ID, compiler executable digest and provenance path from `zig env`, and performs the same native fanotify preflight as the pinned Maker. Exit 75 means unavailable; do not treat it as a pass. Use a new output path on the intended worktree filesystem and an isolated build slot. No external build input, project code, C file, existing cache or qualification action is touched.

The probe uses the same fixed source tree with separate ordinary and watch cache/install roots. Optional `--bootstrap-seed PATH --bootstrap-seed-sha256 DIGEST` uses a known compiler-tool-only seed; the digest and strict object inventory are checked independently before copying it into each private mode global cache. Otherwise both globals start empty. The imported Zig source changes through alpha → bravo → gamma → deliberate malformed syntax → alpha. Ordinary `-fno-incremental` and persistent `-fincremental --watch` must run identical stdout/exit checks for the valid values and refuse the invalid edit. The fixture checks the actual compiler's PID and process start time across the first three successful watch updates; a correct result with a restarted compiler is not incremental reuse. It records raw wall times, build summaries, executable digests and input digests. The watch elapsed interval includes the filesystem event/debounce and log observation, but excludes the fixed rearm delay; ordinary elapsed covers the whole fresh command. A tiny fixture establishes functional availability and compiler identity, not meaningful ZXSH iteration savings.

Only after a future pinned compiler fixes the stale install result and the tiny fixture passes, use a private **fixed** ZXSH worktree, the same verified toolchain, Debug and the same target and selected test. Compare standard ordinary builds against a watch process using private cache roots, after a bounded deterministic Zig-only A/B/revert edit that changes an observable test outcome and an invalid edit that must refuse. Watch must rerun the focused test for each change and never report old output as a successful update. Record cold build, repeated successful edit-to-test, revert, refusal/recovery, actual persistent process and peak RSS; compare both variants under an otherwise idle native build slot. No optimization claim unless repeated edit CPU/wall gains are material beyond same-product noise. Preserve original broad/native qualification and no new release artifact.

Rejected current command shape, retained only as a future hypothesis requiring both the tiny and real app proof:

```sh
./zig build --build-file apps/zxsh/build.zig \
  -Dtarget=x86_64-linux-musl -Doptimize=Debug -Dnative-tests=true \
  test-focused -Dtest-filter='<owned test>' -j1 -fincremental --watch \
  --cache-dir '<private incremental local>' --global-cache-dir '<private global>' \
  --prefix '<private development install>'
```

Do not combine this with the cross-worktree stable stage helper, shared cache, branch switching, production artifacts, full qualification, or edits to C/header/assembly/build/manifest/toolchain inputs. Stop the watcher and discard its private local state before any such edits. No driver, persistent service or new default is warranted until the measured benefit and correctness gates both pass.

## Retained final raw observations

Exact `observations.jsonl` (six completed rows; the rejected stale output is recorded above because no successful row was emitted):

```jsonl
{"mode": "ordinary", "edit": 0, "value": "alpha", "status": 0, "elapsed_ns": 17779045197, "output": {"stdout_hex": "616c7068610a", "sha256": "1ce5102659b86de15bc3bf6321a4cb58c919ee7bf9d14ec33b7541dfc0e8430c"}, "payload_sha256": "722900c9b56eb1edc907ab348df5b81ae16858f3cac0d340ce83b63f48574498"}
{"mode": "ordinary", "edit": 1, "value": "bravo", "status": 0, "elapsed_ns": 1371851482, "output": {"stdout_hex": "627261766f0a", "sha256": "6d28286cb4082dc1bff7f6579d1c108a9537962c1e4f39845d74c7aa7ed0e62a"}, "payload_sha256": "ba06c0134a614ad2ceaaf837391f6e52b2b47cae8fb95ee59f817d342924828a"}
{"mode": "ordinary", "edit": 2, "value": "gamma", "status": 0, "elapsed_ns": 871065091, "output": {"stdout_hex": "67616d6d610a", "sha256": "08212fdcef6e62222c6592c899e660635bcdd3684bf05ab21f446d285d8718e6"}, "payload_sha256": "c459520332bc283a837daf1873f69aec4999a248b56e1e6f4e0b0cd981ed61bb"}
{"mode": "ordinary", "edit": 3, "value": null, "status": 1, "elapsed_ns": 168313517, "output": null, "payload_sha256": "11c94470d03ab92d1df4f8afe75357ca6119d4e0cce995ae5de607acb8613d8b"}
{"mode": "ordinary", "edit": 4, "value": "alpha", "status": 0, "elapsed_ns": 869429795, "output": {"stdout_hex": "616c7068610a", "sha256": "4860cd823f5a58f47a3ae5f67fe62e00f57bd790855b3259339b39248194521a"}, "payload_sha256": "722900c9b56eb1edc907ab348df5b81ae16858f3cac0d340ce83b63f48574498"}
{"mode": "watch", "edit": 0, "value": "alpha", "status": "success", "elapsed_ns": 15817399868, "output": {"stdout_hex": "616c7068610a", "sha256": "4dc1e2af5dc4905fb5fc737d8ad7e9991b6340bd8f77fc58ec23825790283d6c"}, "compiler_children": [], "payload_sha256": "722900c9b56eb1edc907ab348df5b81ae16858f3cac0d340ce83b63f48574498"}
```

Exact `watch.log`:

```text
Build Summary: 3/3 steps succeeded
install success
+- install watch-probe success
   +- compile exe watch-probe debug x86_64-linux-musl success 7s

Build Summary: 3/3 steps succeeded
install success
+- install watch-probe cached
   +- compile exe watch-probe debug x86_64-linux-musl success 165ms

```

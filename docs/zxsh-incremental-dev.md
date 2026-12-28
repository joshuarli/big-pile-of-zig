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

## Next evidence (not yet run)

```sh
python3 -I scripts/test-zig-incremental-watch.py \
  --zig "$PWD/zig" --compiler-sha256 "$VERIFIED_OWNED_COMPILER_SHA256" \
  --output "$PWD/.work/tmp/incremental-watch-probe" --isolated
```

Use the SHA-256 of the actual compiler executable from the already verified owned toolchain payload, not the launcher checksum. The probe checks version, owned build ID, compiler executable digest and provenance path from `zig env`, and performs the same native fanotify preflight as the pinned Maker. Exit 75 means unavailable; do not treat it as a pass. Use a new output path on the intended worktree filesystem and an isolated build slot. No external build input, project code, C file, existing cache or qualification action is touched.

The probe uses the same fixed source tree with separate ordinary and watch cache/install roots. The imported Zig source changes through alpha → bravo → gamma → deliberate malformed syntax → alpha. Ordinary `-fno-incremental` and persistent `-fincremental --watch` must run identical stdout/exit checks for the valid values and refuse the invalid edit. The fixture checks the actual compiler's PID and process start time across the first three successful watch updates; a correct result with a restarted compiler is not incremental reuse. It records raw wall times, build summaries, executable digests and input digests. The watch elapsed interval includes the filesystem event/debounce and log observation, but excludes the fixed rearm delay; ordinary elapsed covers the whole fresh command. A tiny fixture establishes functional availability and compiler identity, not meaningful ZXSH iteration savings.

After the tiny fixture passes, use a private **fixed** ZXSH worktree, the same verified toolchain, Debug and the same target and selected test. Compare standard ordinary builds against a watch process using private cache roots, after a bounded deterministic Zig-only A/B/revert edit that changes an observable test outcome and an invalid edit that must refuse. Watch must rerun the focused test for each change and never report old output as a successful update. Record cold build, repeated successful edit-to-test, revert, refusal/recovery, actual persistent process and peak RSS; compare both variants under an otherwise idle native build slot. No optimization claim unless repeated edit CPU/wall gains are material beyond same-product noise. Preserve original broad/native qualification and no new release artifact.

Potential command shape, pending the tiny and real app proof:

```sh
./zig build --build-file apps/zxsh/build.zig \
  -Dtarget=x86_64-linux-musl -Doptimize=Debug -Dnative-tests=true \
  test-focused -Dtest-filter='<owned test>' -j1 -fincremental --watch \
  --cache-dir '<private incremental local>' --global-cache-dir '<private global>' \
  --prefix '<private development install>'
```

Do not combine this with the cross-worktree stable stage helper, shared cache, branch switching, production artifacts, full qualification, or edits to C/header/assembly/build/manifest/toolchain inputs. Stop the watcher and discard its private local state before any such edits. No driver, persistent service or new default is warranted until the measured benefit and correctness gates both pass.

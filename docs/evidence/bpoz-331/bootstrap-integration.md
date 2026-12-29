# BPOZ-331 native helper/bootstrap integration handoff

**Ready for a single staged integration tranch after the canonical #198
qualification. No production caller or pin changed.** Actual native cache
and capability helper behavior is independently proved on both supported
architectures; [validator shadows](native-shadow.md) are independently green.
ARM64 ZXSH evidence uses prior exact `8dbf435a`, not the final combined
ARM64 source; the final product remains an explicit gate.

## New exact evidence

1. [52441443831](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52441443831):
   on both native hosts the exact published b293 binary and original
   qualification cache were verified, original cache loaded, and bootstrap
   saved the image. The external verifier was wrong: it asserted archive
   config digest equals Docker image .Id. Both failed at
   `bootstrap.py:56 assert config_sha==expected`; capability did not run.
2. [52441729726](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52441729726):
   corrected verifier passes the live cache step on both native hosts.
   Published Rust b293 loads before any container/ZXSH source build. Rust
   and native Zig each save and reload the actual image via the exact
   `qualification_image.xsh` blob
   `4c2201c9c11c3232c8aa821d698ebfc6f34d9dd4`; archive config hash,
   nine rootfs layer diff IDs, original image .Id and untouched original
   cache tar hash all match. Saved archive nonempty and no temporary leak.
   Capability verifier failed independently *before XSH invocation*:
   actual apk v3 `apk info -v musl` emitted description, URL and package
   size, not version (AMD64 654 KiB, ARM64 706 KiB).
3. [52441979207](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52441979207):
   capability-only proof passes all four observations on each real
   native image (published Rust/natively built Zig, legacy-exact/explicit
   package provenance). Uses actual unique installed `P:musl` stanza
   and `V:` field, not interpreter introspection or remote metadata.
   Both actual Python donors report `libc="musl", libc_version="1"`
   while both installed package records identify `musl-1.2.6-r2`.
   **Keep existing serialized `libc_version="1"` unchanged** and record
   exact package provenance independently; never silently replace legacy
   value with package version, and do not infer libc from a static XSH ELF.
   System name/machine, kernel, block size and bracketed available blocks
   match the actual old helper. Source blob
   `1520dcdd5e329e6ebab66af9adf592b79623a45e`.

All six raw artifacts were independently ZIP SHA-256 verified, CRC-checked,
and committed unchanged, with [structured receipts](bootstrap-receipts.json).
The two original verifier failures are preserved above rather than counted
as candidate regressions/passes. Actual cache identifiers:

| Target | Original cache SHA-256 | Docker image ID | Config hash |
| --- | --- | --- | --- |
| AMD64 | 2bf2d0f2cb34be28204181f00420ef42f85a8d19ffb87afe027e2d707d00d3d4 | 61dc9a578997fdf35d5ece06cc73a49e9757a842c9ac096a250cce2760ef30ba | 85291979a18decf6c1fb856f3935b0a8f44c7933e14935a3a2ae3a20fe81dc12 |
| ARM64 | 59dff98720964c1a720af43dbb5c7fdaab1d370f61751d2b08b45bf7e376b8d0 | c3b805353f3a40d00590ae63c377cbc5f8c496361152efd5f93e8429fd4b9255 | b1520a572973fd667bc6ad9880653116a34d50f520a20f7655e665d36b2b4329 |

Original per-product invocations and all rootfs digests are retained in
the archives; different saved archive hashes reflect distinct temporary
tags/presentation, not a different image identity. Corrected archive IDs:
18110588072 and 18111871538; capability-only artifact IDs 18110298787
and 18111761361.

## Minimal integration sequence (after #198)

1. Merge the exact checker/helper candidates and the existing strict
   tests against current structured-primary donor. Confirm main's donor,
   registry and CI envelope against [native-shadow.md](native-shadow.md).
   Preserve all Python donors and historical valid artifact controls while
   running the first integrated shadow. Do not enable Python fallback.
2. Host acquisition must precede `.github/workflows/ci.yml`'s Restore/Load
   qualification-image step **and also precede the aggregate validator**.
   Use the existing Buildlib runtime-acquisition shell, not a source-built
   ZXSH (that would require the very image/qualification being bootstrapped).
   Buildlib v0.16.1 exact commit `c15befa75a744f5b6f6e3b48de2b0691a8894096`,
   `bootstrap/buildlib-tasks` blob `aabac0a4fb9e00a86b71a7f1f142a0286e6cfbf4`,
   exposes `select_target`, `parse_lock`, `select_cache`,
   `acquire_runtime`. The existing Buildlib tool table does not include
   XSH as an ordinary `setup` tool; reuse its existing independent runtime
   acquisition instead of creating an unsupported tools.lock entry. Copy
   the [tested release asset pins](qualification-bootstrap.xsh-runtime.lock)
   into a consumer-owned runtime lock, using the existing Buildlib schema.
   Exact source-pinned bootstrap helper and asset lock must be acquired
   before execution. The direct published assets and native execution were
   proved above; this specific Buildlib splice still requires integrated
   replay.
   
   Minimal host path wrapper (source vendored/pinned Buildlib helper and
   lock, outside a worktree's untracked state):

   ```sh
   set -eu
   buildlib_program=bpoz-qualification-xsh
   . "$BUILDLIB_TASKS"
   select_target
   parse_lock "$BPOZ_RUNTIME_LOCK"
   [ -n "$runtime_url" ] || fail "missing locked qualification runtime"
   select_cache
   acquire_runtime "$cache"
   printf '%s\n' "$runtime_product"
   ```

   Assign its verified absolute result to `BPOZ_QUALIFICATION_XSH` for
   each fresh CI job, outside the BPOZ checkout. Buildlib verifies asset
   size/SHA and startup and accepts a verified preseeded local artifact;
   no dependency on the eventual native ZXSH product. An absent or corrupt
   runtime is a hard error, not permission to select PATH/Python. Host
   `qualification_image.xsh load|save`, `check_record.xsh qualification-out/linux-qualification`,
   and `check_sharded_record.xsh qualification-shards-ARCH` use that
   absolute interpreter and the existing unmodified environment contract
   (`QUALIFICATION_IMAGE_TAR`, image tag, `EXPECTED_REVISION`,
   `QUALIFICATION_ARCH`).
3. `scripts/verify-linux-container.sh` must preserve exact existing source
   clean-check, architecture, cache and image provenance. Bind the verified
   external bootstrap executable at a fixed read-only location (e.g.
   `/opt/laputa/bpoz-qualification-xsh/xsh`) before invoking
   `container-inner.sh`; native qualification already runs as root.
   If a later non-root gate needs the bootstrap, mount a separately
   authenticated immutable 0555 copy from a private staging directory;
   do not change the shared Buildlib cache permissions. Do not add egress
   or runtime downloads to the isolation profile. Inside the container,
   authenticate the image's unique installed musl package record with
   its locked image+Python provenance. Call `capabilities.xsh musl 1`
   for exactly the currently qualified image profile; preserve existing
   capability fields and keep package inventory separate. If an image
   or Python toolchain changes, repeat the small native capability
   proof and bind the new legacy value explicitly, not as a guessed
   compatibility constant.
4. Integrate the existing named-stream probe proposal
   (`e67a4fce`, probe blob
   `455d16efd2167ac1db605a3eced391823e9c47e3`) **only** under the original
   qualified isolation contract. There are exactly two production
   probe call sites: outer `tests/gates/linux/container-inner.sh` with
   hidden marker; fresh/relocated `run_isolation` in `scripts/gate-linux.sh`.
   Copy the frozen XSH probe into the fresh workspace as the Python probe
   is copied today. Keep the same absolute runtime accessible across
   relocation. Guarded opt-in is only set inside the existing verified
   sandbox invocation, with marker/source denial, loopback, no route,
   namespace and sentinel checks maintained. Preserve both original
   success strings and strict status handling. Do not execute positive
   egress controls outside the authorized isolation. Earlier separate
   native witnesses qualify this stronger named-stream control in that
   exact scope, not generic socketpair equivalence; verify the exact
   selected bootstrap and final native product in the actual integrated
   isolation envelope before caller activation.
5. One integration tranche: run native host bootstrap and all targeted
   validator+helper shadows on the final exact artifact pair; run the
   actual original isolation profile (outer/fresh/relocated) with
   unchanged Zig consumer and original Python control alongside the
   new probe; confirm locked immutable cache both hit and fresh-image
   cases; then run independent affected CI gates. Only after this
   evidence and #198 qualification select XSH callers by default.
   Preserve native proof source pins (ARM64 here is prior 8dbf).
   Do not drop Python entry points until the no-caller inventory is
   verified and legacy fixture ownership is replaced. Existing
   `test-zxsh-drift.py`, TLS interoperability CPython and the Python
   test oracle are separate concerns; do not claim Python removed from
   the qualification image by porting these five helper callers.

No production file changed. The only remaining work is exact final
integration/caller qualification and eventual removal of Python callers
under that proven bootstrap/ownership contract.

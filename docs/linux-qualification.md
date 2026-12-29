# Native Linux qualification

This document records how the final revision is qualified on native Linux and
how the evidence is retained. It is the Linux counterpart of the macOS gate in
`scripts/gate.sh`; it does not replace or weaken that gate.

## Isolation equivalence

`scripts/gate-linux.sh` runs the committed-tree milestone gates through
`tests/gates/linux/sandbox-exec`. The macOS profile properties and their Linux
mechanisms are:

| macOS gate property | Linux mechanism | Proof |
| --- | --- | --- |
| Inbound only from `localhost` | New network namespace with only `lo` brought up | M0–M4 consumers use in-process loopback peers; M4 SSH peer listens on 127.0.0.1 |
| Outbound only to `localhost` | No route to any other network in the namespace | `tests/gates/linux/probe.xsh` requires a TCP connect to 1.1.1.1:443 to fail |
| `AF_UNIX` system sockets allowed | Unix sockets are unaffected by the network namespace | `probe.xsh` exercises a named Unix stream; `tests/gates/linux/src/main.zig` independently exchanges bytes over anonymous `socketpair(AF_UNIX)`, checks EOF and closes both peers |
| Deny reads of original source and snapshot | Paths from the profile's `(subpath "...")` clauses are covered with tmpfs (directories) or an empty bind mount (files) in a mount namespace | `tests/gates/linux/src/main.zig` requires a read of `libs/stdx/src/root.zig` in the original checkout to fail |
| Sentinel `curl`, `wget`, `ssh`, `nc` on `PATH` | Same sentinels, unchanged gate.sh | Gate and isolation profiles fail if a sentinel log is written |
| Fresh and relocated caches | Two independent cache directories and a relocated workspace | Each gate prints `passed with an independent cache`; isolation and offline profiles check cache population directly |

`unshare -mn` is used when the container has `SYS_ADMIN` and `NET_ADMIN`; the
local OpenSSH peer needs `setgroups`, which a user namespace without
`--setgroups allow` denies. On a host without those capabilities the shim falls
back to `unshare -Urmn`; M4 then reports `unavailable` instead of claiming a
pass. `tests/gates/linux/tar` extracts the pinned compiler with `-o`, because
BusyBox tar otherwise tries to restore an archived uid that is outside the
namespace mapping.

## Execution classes

A profile is one of `native`, `emulated`, `cross-compiled` or `skipped`, and its
outcome is `pass`, `fail`, `skip` or `unavailable`. The classes are never
collapsed: a cross-compiled binary or a skipped capability case is not an
executed native test, and an emulated Rosetta run that kills every compiler
invocation records `unavailable`, not `pass`. `verify-linux-container.sh`
reclassifies a `linux/amd64 native` request on an Apple Silicon host as
emulated. Native x86_64 coverage comes from the x86_64 CI runner.

## Required profiles

`all` runs:

1. `isolation` — the isolation controls above, fresh and relocated.
2. `M0`, `M1`, `M2`, `M3`, `M4` — the committed-tree milestone gates.
3. `offline` — `check`, `stdx` unit, component and graph lanes in fresh and
   relocated committed-tree checkouts with isolated source reads. CI partitions
   this logical profile into `offline-checkout` and `offline-relocated`;
   `offline` remains the unsharded local and final-qualification lane.
4. `tests` — the contract registry lane, `stdx`, the component lane, the HTTP
   corpus fuzz lane, and the unit lane of every module named as a required
   behavior runner in `tests/xsh-contract/registry.tsv`. The module set is read
   from the registry, so adding or removing a required module changes the lane
   set rather than leaving coverage silently behind. Every process exit is
   checked. CI partitions this logical profile into `tests-compress`,
   `tests-system` and `tests-network`; `tests` remains the unsharded local and
   final-qualification lane.

The list includes the Linux-only `sys` and `netlink` unit and live cases: the
live probe records `not-run` when the kernel denies access, but a required
module count still has to be positive and every registered case has to emit its
`xsh-contract: case <case> pass` marker. A pre-existing null-value failure in
`walk` (BPOZ-84) must remain visible rather than be removed from coverage. The
root fuzz mutation lane reports failures independently of the corpus lane
(BPOZ-21, #178); the corpus lane's own exit status is recorded here.

## Host capabilities

`tests/gates/linux/capabilities.xsh` records libc and its version, ABI, kernel
release, filesystem fragment size and available blocks for the independently
verified qualification image. `direct_host_capabilities.xsh` supplies the
generic direct-host result using the validated native loader witnesses in
`host_libc.xsh`, not the static XSH interpreter's libc. Each `results.json`
also records the exact revision, host, compiler's native target, compiler
version, caller execution attestation, and the per-profile exit status and log
path. The qualification image uses the fleet Alpine base, the fleet OpenSSH client,
and the same LibreSSL-backed server as the standalone OpenSSH peer. It also
carries the owned Rustls Python interpreter used by TLS interop, so a shard has
no host-side tool setup beyond checkout and the cached image. The gate uses the
vendored Zig compiler.

## Commands

```
./scripts/gate-linux.sh isolation
./scripts/gate-linux.sh offline
VERIFY_EXECUTION=native ./scripts/gate-linux.sh M0
VERIFY_EXECUTION=native ./scripts/gate-linux.sh all
./scripts/verify-linux-container.sh arm64 native <clean-checkout> <out-dir> qualify
./scripts/verify-linux-container.sh amd64 native <clean-checkout> <out-dir> qualify
```

The source checkout passed to the container helper must be a clean full git
checkout with a real `.git` directory, because `verify` and the gates record
HEAD. A linked worktree's `.git` file is not valid inside the container; clone
the branch into lane scratch first. Scratch stays under `.work/tmp`.

## Continuous integration

`.github/workflows/ci.yml` runs `make test-ci` on native x86_64 and arm64
runners. That target runs `verify-linux-container.sh <arch> native "$(pwd)"
qualification-out qualify`. CI fans the logical profile set out by runner:
`isolation` and `M0` share one shard, `M1` through `M4` each have one, the
logical `offline` profile runs as `offline-checkout` and `offline-relocated`,
and the logical `tests` profile runs as `tests-compress`, `tests-system` and
`tests-network`. On amd64, `tests-network` shares the runner and
compiler cache of `tests-compress`, so the fanout needs 19 concurrent Linux
slots rather than 20; the profile still runs once on each architecture. Each shard passes its comma-separated profile
list through `GATE_LINUX_PROFILES` and executes in the same qualification
container.

The qualification image is rebuilt when the Dockerfile or its copied inputs
change; otherwise the Actions cache supplies the image. The key has no fallback
key. The Dockerfile contains every external APK archive's exact SHA-256 and
architecture, including the dependency closure, so the existing cache key
includes the lock itself. Image bases and non-APK downloads remain digest- or
checksum-pinned. An unavailable or changed archive fails the build rather than
allowing a repository to choose another version.

The initial package lock is derived from the two existing digest-pinned fleet
Alpine 3.24.2 image databases (29 packages each) and the official Alpine v3.24
main/community indexes read on December 28, 2026 UTC. The original apk-tools
3.0.8 resolver, using the image's trusted keys and checksum-verified local
indexes, selected the same 41 additions on AMD64 and ARM64. They include the
util-linux split packages selected by `install_if`, not just the util-linux
metapackage. The digest-pinned AMD64 musl-toolchain database selected
pkgconf 2.5.1-r0 and zlib-dev/zlib-static 1.4-r0, with no upgrades or removals.
The ARM64 toolchain manifest is present, but its package-database layer was
unavailable to the metadata-only check (HTTP 404); the actual ARM64 build must
confirm the same transaction.

The input index archive SHA-256 identities for that resolver receipt are:

| Architecture | Main | Community |
| --- | --- | --- |
| x86_64 | `4f88d5dc4a179b598caf9f5e6d98b1d7f913b6f3948b6fa0989f8e5f572b9827` | `df3381ceba4d55761a0190c6077a589958d4a049122541d67887ce4435d1dc0e` |
| aarch64 | `16dd7d28b49012a53c5c70c0f50ec10485e987069fba811744acf23da19c864e` | `fb6ad5726474cb0fe9e892e35f87b91cf467e2abfe4982c01ae9fa3a1de32f92` |

These index receipts explain package selection; the independent archive hashes
in the Dockerfile, not a mutable index URL, govern future builds.

A second network-disabled resolver check using all 86 individually signature-
verified APK archives reproduced the exact selected 41 additions on both
qualification architectures and the three AMD64 build additions. Withholding
libsodium failed to satisfy minisign instead of reaching a repository. Offline
runtime removal selected the same 13 removals on each architecture. The 82
existing archive checksums match Stuff's append-only mirror manifest
at `1381fe95b824b2209c8f01868c1e52048cdee31c`; the two remaining packages,
libsodium and minisign, each have an independently checked official archive for
both architectures. Prefer the existing content-addressed mirror; where it
does not yet serve an archive, the exact versioned official URL and checksum
remain locked. This receipt fetched 30 archives from the mirror and 56 from the
official versioned URLs. The image installer runs without network, repositories, or
package cache, requires trusted signatures, and compares the installed
package set against the original base set plus every locked archive. The
runtime peer package removal likewise runs offline. A clean rebuild must pass
this check and all unchanged native qualification profiles on each architecture.
The previous cold-image logs did not retain package inventories, so this
metadata-only comparison is not a claim of bit-identical historical images.
Each shard log records the loaded image ID; different image content is not
interchangeable. BPOZ-331's container route additionally checks an immutable
normalized package identity and four donor-file digests before the XSH
isolation and capability consumers run. The package identity is independent
of build timestamps/config IDs, but is not a claim of bit-identical full
rootfs images. See [the receipt](evidence/bpoz-331/image-identity.json) and
[scope and gate](evidence/bpoz-331/image-caller-activation.md). The native
XSH bootstrap scratch-stage URL and checksum are checked against the same
Buildlib consumer runtime lock used by the host-side validators. Image
load/save use the qualified host XSH helper. Direct generic
`gate-linux.sh` invocation uses its separate documented native dynamic
glibc/musl host qualification envelope and the same guarded XSH isolation
probe, rather than the interpreter-specific Python legacy capability
oracle. The immutable OCI route and qualification's privilege envelope are
unchanged; glibc direct-host portability is not fleet shipping policy.
The maintained XSH suites preserve the former Python oracle contracts:
93 single-record controls, 53 structured sharded controls plus six actual
native artifact controls, and 21 image/package controls. They run through
`scripts/qualification-xsh.sh` before aggregate validation. The direct-host
and anonymous socketpair controls are independent of the named-stream
probe. See [oracle equivalence](evidence/bpoz-341/oracle-suite-equivalence.md),
[socketpair controls](evidence/bpoz-341/socketpair-local.md) and
[direct-host evidence](evidence/bpoz-341/direct-host-libc-local.md). The
retired Python helper and test files remain available in Git history at
the qualified predecessor; none is an active caller or fallback. CPython
remains a separate TLS/drift interop fixture.

`tests/gates/linux/check_record.xsh` requires each shard record's revision to
equal `${{ github.sha }}`, its compiler to be 0.17.1, and at least one profile
to have executed. The shard uploads `qualification-out/linux-qualification/` as
`qualification-linux-<arch>-<shard>-<sha>`. A downstream `linux-evidence`
job downloads both architectures' shard artifacts and runs
`tests/gates/linux/check_sharded_record.xsh` for each architecture. That check
requires every shard record to be native, passing, and targeted at the matrix
architecture; the union to contain the required profile set without duplicates;
and the structured execution receipts to show every required module unit
step and fixed test step succeeded in exactly one shard with a native test
execution. The shard
count is deliberately not part of the contract; the union is. It uploads both
shard record directory trees together as `qualification-linux-<sha>`.

## Known gaps on Linux

- The `net` admission-bounds case used to let either operation take the single
  active permit. When the second one won, the first blocked behind it and
  `wait` reached the runner's 10-minute timeout. The replay now waits for the
  first operation's DNS phase before admitting the second; 50 filtered runs
  finish with zero hangs and the case stays required.
- The `rootfs/metadata-sparse-copy` observation was recorded where the
  filesystem did not report sparse extents. Filesystems that report them now
  get an explicit `skipped-target` line instead of a false mismatch; the
  recorded bytes are not rewritten.
- The BPOZ-84 `walk` null-value failure did not reproduce in the digest-pinned
  container: the lane passes with executed tests. It remains in the `tests`
  profile, so a recurrence stays visible instead of being removed from
  coverage.
- The root HTTP fuzz mutation lane fails on target errors, crashes, hangs,
  unavailable execution, and short mutation budgets (BPOZ-21, #178). The
  qualification lane records corpus replay and deliberately failing mutation
  controls separately; the pinned compiler's own `--fuzz` flag and standalone
  package builds retain the upstream limitation described in `docs/commands.md`.
- Rosetta kills every compiler invocation on an Apple Silicon host, so an
  emulated linux/amd64 run records eight `unavailable` profiles with zero
  executed lanes, never a pass. Native x86_64 runs in CI.

## Recorded evidence

The final candidate is qualified at one frozen revision with:

```
./scripts/verify-linux-container.sh arm64 native <clean-checkout> out qualify
```

The retained `out/linux-qualification/results.json` records the exact revision,
target, compiler, execution class and the status of all eight native profiles
(`isolation`, `M0`–`M4`, `offline`, `tests`). This final-qualification record is
the unsharded layout; CI uses the sharded artifact layout described above.
Every required case emits its `xsh-contract: case <case> pass` marker in the
module log, including the live netlink probes; off-host observations emit
`skipped-target` instead of a false mismatch. Logs are in
`out/linux-qualification/logs/`.

Earlier revisions in this campaign recorded `M1=fail` for an unprefixed xattr
name, `datetime`/`ssh` failures for missing zoneinfo and `ssh-agent`, a `tests`
failure from the net admission race and a sparse-copy mismatch, and an `M3`
`BADF` panic from closing the listener before joining its accept thread. All
four are fixed; none is removed from coverage.

Emulated `linux/amd64` on the same host records eight `unavailable` profiles
with zero compiler invocations; it is not a pass. Artifacts are not committed; `results.json` must match the revision
it claims.

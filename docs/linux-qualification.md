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
| Outbound only to `localhost` | No route to any other network in the namespace | `tests/gates/linux/probe.py` requires a TCP connect to 1.1.1.1:443 to fail |
| `AF_UNIX` system sockets allowed | Unix sockets are unaffected by the network namespace | `probe.py` exchanges bytes over `socketpair(AF_UNIX)` |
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
emulated. Native x86_64 coverage needs a real x86_64 host and was not available
for this revision.

## Required profiles

`all` runs:

1. `isolation` — the isolation controls above, fresh and relocated.
2. `M0`, `M1`, `M2`, `M3`, `M4` — the committed-tree milestone gates.
3. `offline` — `check`, `stdx` unit, component and graph lanes in fresh and
   relocated committed-tree checkouts with isolated source reads.
4. `tests` — the contract registry lane, `stdx`, the component lane, the HTTP
   corpus fuzz lane, and the unit lane of every module named as a required
   behavior runner in `tests/xsh-contract/registry.tsv`. The module set is read
   from the registry, so adding or removing a required module changes the lane
   set rather than leaving coverage silently behind. Every process exit is
   checked.

The list includes the Linux-only `sys` and `netlink` unit and live cases: the
live probe records `not-run` when the kernel denies access, but a required
module count still has to be positive and every registered case has to emit its
`xsh-contract: case <case> pass` marker. A pre-existing null-value failure in
`walk` (BPOZ-84) must remain visible rather than be removed from coverage. The
fuzz mutation lane's known zero-exit model mismatch (BPOZ-21) stays a separate
open finding; the corpus lane's own exit status is recorded here.

## Host capabilities

`tests/gates/linux/capabilities.py` records libc and its version, ABI, kernel
release, filesystem fragment size and available blocks. Each `results.json`
also records the exact revision, host, compiler's native target, compiler
version, caller execution attestation, and the per-profile exit status and log
path. The qualification image uses the fleet Alpine base, the fleet OpenSSH client,
and the same LibreSSL-backed server as the standalone OpenSSH peer. The gate
uses the vendored Zig compiler.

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

## Workflow shape for the integrator

This lane does not edit `.github/workflows/**`. The root workflow needed to
retain evidence tied to the exact integrated revision has this shape:

1. On `push` to `main` and on pull requests, check out the repository with full
   history (`fetch-depth: 0`) so the revision and compiler identity can be
   recorded.
2. Add a native `linux/amd64` job on a real x86_64 runner. Check out, run
   `VERIFY_EXECUTION=native ./scripts/gate-linux.sh all` with the host
   prerequisites (`git`, `python3`, `jaq`, `ripgrep`, `unshare`, `ip`, `tar`,
   `openssh-server`), and upload `zig-out/linux-qualification/` as an artifact
   named with the commit SHA.
3. Add a native `linux/arm64` job (or a self-hosted arm64 runner), using the
   digest-pinned container path:
   `./scripts/verify-linux-container.sh arm64 native "$GITHUB_WORKSPACE" out qualify`;
   upload `out/linux-qualification/`.
4. Add a macOS arm64 job that runs `VERIFY_EXECUTION=native ./zig build verify`
   and uploads `zig-out/verify/`. Do not mark it green on manually printed PASS
   lines; require the structured record and its lane counts.
5. On Apple Silicon, do not schedule a `linux/amd64` lane in this workflow. If
   one is scheduled elsewhere, pass `emulated`; the helper records unavailable
   instead of a false pass.
6. Require the artifacts' `revision` to equal `${{ github.sha }}` and the
   artifact's compiler/target to match the pinned bundle before a job can be
   considered qualifying evidence.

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
- The HTTP fuzz mutation lane can report a model mismatch and still exit zero
  (BPOZ-21). This lane records the corpus lane's own exit status; the mutation
  defect remains a separate open finding.
- Native linux/x86_64 is deferred by the owner until a real x86_64 Linux host
  is available. Rosetta kills every compiler invocation on this Apple Silicon
  host, so an emulated run is recorded as eight `unavailable` profiles with
  zero executed lanes, never as a pass.

## Recorded evidence

The final candidate is qualified at one frozen revision with:

```
./scripts/verify-linux-container.sh arm64 native <clean-checkout> out qualify
```

The retained `out/linux-qualification/results.json` records the exact revision,
target, compiler, execution class and the status of all eight native profiles
(`isolation`, `M0`–`M4`, `offline`, `tests`). Every required case emits its
`xsh-contract: case <case> pass` marker in the module log, including the live
netlink probes; off-host observations emit `skipped-target` instead of a false
mismatch. Logs are in `out/linux-qualification/logs/`.

Earlier revisions in this campaign recorded `M1=fail` for an unprefixed xattr
name, `datetime`/`ssh` failures for missing zoneinfo and `ssh-agent`, a `tests`
failure from the net admission race and a sparse-copy mismatch, and an `M3`
`BADF` panic from closing the listener before joining its accept thread. All
four are fixed; none is removed from coverage.

Emulated `linux/amd64` on the same host records eight `unavailable` profiles
with zero compiler invocations; it is not a pass and native x86_64 remains
deferred. Artifacts are not committed; `results.json` must match the revision
it claims.

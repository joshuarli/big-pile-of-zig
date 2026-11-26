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
path. The pinned container is
`alpine:3.23@sha256:469c9ea410b9215eaee7976ba6c0639039b444be8e5d638f7abbada189971eb2`;
only the lane prerequisites are installed and the compiler stays vendored.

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

- The `net` unit lane's `active and pending admission bounds reject excess
  work and recover` case reaches the runner's 10-minute timeout in the
  digest-pinned container. The runner retries with a different seed and the
  retry passes, but the first failure makes the `tests` profile fail. The hang
  is not removed from coverage; native linux/arm64 stays unqualified until it
  is fixed.
- The `rootfs/metadata-sparse-copy` replay records
  `false, false, true, true, false` at the XSH baseline. On the container
  filesystem `SEEK_HOLE` reports the deliberately created holes, so the replay
  produces `true, true, true, true, true`. No capability-specific normalization
  has been added; the case is reported as a failure rather than hidden, and
  native linux/arm64 stays unqualified until the observation is reconciled.
- The BPOZ-84 `walk` null-value failure did not reproduce in the digest-pinned
  container at this revision: the lane passed with executed tests. It remains
  in the `tests` profile, so a recurrence stays visible instead of being
  removed from coverage.
- The HTTP fuzz mutation lane can report a model mismatch and still exit zero
  (BPOZ-21). This lane records the corpus lane's own exit status; the mutation
  defect remains a separate open finding.
- Native linux/x86_64 is deferred by the owner until a real x86_64 Linux host
  is available. Rosetta kills every compiler invocation on this Apple Silicon
  host, so an emulated run is recorded as eight `unavailable` profiles with
  zero executed lanes, never as a pass.

## Recorded evidence

Final repair revision `0f62375e82676f4ad8846a970ee21aaa785b66b3`, native
`linux/arm64` in the digest-pinned Alpine container:

```
./scripts/verify-linux-container.sh arm64 native <clean-checkout> out qualify
  exit 1; results and logs retained
```

The retained `out/linux-qualification/results.json` has `native=8`,
`emulated=0`, `cross_compiled=0`, `pass=7`, `fail=1`, `skip=0`,
`unavailable=0`. Profile statuses: `isolation=pass`, `M0=pass`, `M1=pass`,
`M2=pass`, `M3=pass`, `M4=pass`, `offline=pass`, `tests=fail`. Every required
case emits its `xsh-contract: case <case> pass` marker in the module log,
including the live netlink probes; the `tests` profile fails only on the two
gaps named above. Logs are in `out/linux-qualification/logs/`.

Earlier revisions in this campaign recorded `M1=fail` for an unprefixed xattr
name and then `datetime`/`ssh` failures for missing zoneinfo and `ssh-agent`.
Those prerequisites and the gate consumer are fixed at this revision; the
remaining failures are the two listed above.

Emulated `linux/amd64` on the same host records eight `unavailable` profiles
with zero compiler invocations; it is not a pass and native x86_64 remains
deferred. Artifacts are not committed; `results.json` must match the revision
it claims.

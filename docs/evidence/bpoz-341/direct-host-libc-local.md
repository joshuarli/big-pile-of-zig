# BPOZ-341 direct native host capability and probe tranche

Base `a1ef53b42c587501eae3e49b3c5339f82864cd2c`,
tree `31a4840528a7f234381ac04dc998ff2ced633a99`. The admitted immutable
container and its XSH runtime/identity route from #235 remain unchanged.
This tranche removes the distinct direct-host Python probe/capability
callers, not the frozen Python control suites or unrelated TLS/drift
dependencies.

The actual legacy capability donor is `capabilities.py` blob
d48473ef63e0225bc19d9aa269d0f47193036ad3. Its `platform.libc_ver()`
measures its own interpreter: on glibc it observes native confstr; the
musl interpreter scanner historically reported the loader ABI marker
`1`, distinct from installed package version. The unchanged guard probe
`probe.xsh` blob 455d16efd2167ac1db605a3eced391823e9c47e3 uses named
AF_UNIX streams, not a socketpair equivalence claim.

Pinned native b293 XSH SHA-256
4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f
has the native `elf.inspect`, `system.uname` and `fs.statvfs` APIs.
It has no host-libc confstr API independent of its own static libc.
Use the actual gate executable and fixed native system ELF reporters;
only an inspected absolute native glibc getconf matching the exact
resolved loader is executed. The resolved executable must be exactly
`/usr/bin/getconf` or `/bin/getconf` (including the usr-merge alias), not
an unrelated ELF, nested path, or string-prefix look-alike. Static/non-ELF system paths are not dynamic
witnesses. Actual dynamic conflicts, unresolvable native reporters or
dynamic-loader environment overrides produce explicit unsupported
direct-profile errors, not a Python or PATH fallback. This qualification
envelope is not a fleet glibc shipping allowance.

## Actual legacy behavior and source-only controls

On the existing native x86-64 glibc 2.41 host (kernel 6.18.64, available
4096-byte blocks vary), the old exact Python script and native XSH
prototype agreed on all stable capability fields. In that observation
available blocks were 34678 and 34677 respectively. The final source's
independent ordinary-host replay also agreed, with available blocks 34457
and 34456. Actual native
`/bin/sh` and `/usr/bin/getconf` are ELF64/x86-64/glibc with matching
`/lib64/ld-linux-x86-64.so.2`; the absolute getconf returned
`glibc 2.41`. No package installation.

A real static b293 XSH parent (`PT_INTERP` empty) invoking the same
unchanged Python donor reported glibc 2.41. Independently, a native
authenticated musl busybox shell launched using its exact musl loader in
private scratch, invoking the host's existing glibc Python, reported
glibc 2.41 again. Both initial legacy parent observations had ABI x86_64,
kernel 6.18.64, block size 4096, available blocks 34490, status 0.
In this latter invocation `/proc/$$/exe` was the musl loader, not glibc:
the shell alone cannot establish the host profile.

The final resolver matches the original stable values for both parent
cases, through agreeing native system reporters rather than the static
or standalone-loader parent. Retain the actual raw records:

```json
{
  "legacy_musl_parent": {
    "abi": "x86_64",
    "filesystem_available_blocks": 34475,
    "filesystem_block_bytes": 4096,
    "kernel": "6.18.64",
    "libc": "glibc",
    "libc_version": "2.41"
  },
  "new_musl_parent": {
    "abi": "x86_64",
    "filesystem_available_blocks": 34474,
    "filesystem_block_bytes": 4096,
    "kernel": "6.18.64",
    "libc": "glibc",
    "libc_version": "2.41"
  },
  "new_static_parent": {
    "abi": "x86_64",
    "filesystem_available_blocks": 34476,
    "filesystem_block_bytes": 4096,
    "kernel": "6.18.64",
    "libc": "glibc",
    "libc_version": "2.41"
  },
  "stable_match": true
}
```

A dynamic actual mixed ELF witness pair (host /bin/sh glibc and
authenticated x86-64 musl busybox) instead refused: no claim that arbitrary
mixed or unknown direct-host environments are supported.

The selected native file fixtures were materialized only after verifying
their complete compressed immutable base OCI layer byte size and
SHA-256. Both ELF architectures were read with pinned XSH; the ARM64
files were not executed:

| Target | Base layer SHA-256 | busybox SHA-256 | loader SHA-256 |
| --- | --- | --- | --- |
| aarch64 | `2673a49c6a959909f9aa8c31e514206c62852db1ac8fe8509a71d56baff92056` | `97d52efa149563c8d886e3670e2496d4140d3c54138017afd3a105e0397fae2e` | `32377e6d71725bb019e9ff6d5e9f16b4d5156d6f2c36504191c2d6a7c4d4a44d` |
| x86_64 | `2dc4ba30d7757ee0b35c9225dd381903c41e1ac56030af7b68bae53748c0b616` | `01a989eb4d1d04b0d146c790ac536abd88f374ec74a2e110c58910b840d42045` | `38d022ce7425ff105ccfb53598f606e6e5f5f0a34bfbc793d65e6f34c9d72806` |

Both actual busybox ELFs require `/lib/ld-musl-{machine}.so.1` and
`libc.musl-{machine}.so.1`; their loader SONAMEs match and the native
class, little-endian machine and no loader interpreter are verified.
Fixture alias symlink resolved to the same loader identity. Wrong-loader,
missing-loader, cross-target and actual mixed-witness controls refused.
The actual AMD64 native musl parent test executed only the above verified
private fixture, not a foreign ARM64 binary.

Maintained `test_host_libc.xsh` passes local pinned XSH check/lint/fmt.
It covers real current native reporter and static-parent agreement,
same/mixed/empty loader identities, symlink alias, absent/relative
donor, fake PATH getconf not executed, loader-environment refusal,
and unarmed/visible-marker probe refusals without egress. The actual
offline-preseeded Buildlib runtime path and test launch passed; extra
runtime-path arguments, corrupted bootstrap and a symlinked runtime
cache resolving inside the checkout refused before sandbox setup.
All changed shell files pass syntax checks. The actual gate preflight
reported `cannot acquire locked direct-host XSH runtime` for the invalid
pinned bootstrap and `direct-host XSH cache must live outside the checkout`
for the symlinked cache; no sentinel/installer/namespace setup ran.

This local host is unprivileged (CapEff 0, seccomp 2), with no Docker.
No direct isolation-positive execution occurred: the existing gate
requires namespace/mount support and may install shims under
/usr/local/bin if missing. The next actual direct native isolation gate
requires a separately approved existing disposable namespace-capable
environment, without new privilege expansion or host modification.
## Corrected exact shell invocation and physical cache verification

The initial isolated source at 8e33937d had the literal one-dollar
`/proc/$/exe` in both shell callers. The actual old literal was replayed:
exit 1, "missing actual gate executable /proc/$/exe". Both callers now
expand the live parent PID; the CI script explicitly captures status
and exits without a last-command shell replacement. The gate command
substitution retains the parent until the post-command check.

The exact corrected CI command block ran through the pinned Buildlib
launcher on an initially absent scratch cache using the preseeded
authenticated release asset under native Bash, then from the same
warm cache without the preseed asset under native /bin/sh. Both
returned 0, all maintained controls passed. The exact gate capability
assignment returned 0 and the actual gate shell resolved
`/usr/bin/dash` unchanged before and after the command substitution:

```json
{"abi":"x86_64","filesystem_available_blocks":26442,"filesystem_block_bytes":4096,"kernel":"6.18.64","libc":"glibc","libc_version":"2.41"}
```

The same stable fields were returned by the original runtime-and-script
verification mode. Buildlib bootstrap SHA-256 remained
`414f5b44ba6c546fa7b5490f00bda1b2198b6ea308f6e2005bf01531ba4fd3ad`;
consumer lock SHA-256 before and after acquisition remained
`a9d782daf26983fc5f0e0943ea8f48830d4e8004fcca6fea136f08d9ea63f2d3`.
The cold and warm executable had the exact native XSH SHA above.
The direct preflight now resolves the physical cache and explicitly
fails if that resolution or checkout resolution fails. It reuses the
original runtime identity checks (size, SHA-256, native ELF header and
startup) in a new verify-only mode, before shim installation. The
admitted OCI runtime-and-script and recipe checks are unchanged.

The exact extracted direct preflight accepted the outside cached runtime
and refused both the symlink to a cache inside source and a corrupt
bootstrap before any installer or namespace execution. The verify-only
operation also refused extra arguments, a symlink executable and a
mutated lock digest. The unchanged Docker scratch recipe lock check
returned 0. All checks were confined to private scratch; no actual
direct isolation-positive run occurred.

Additional maintained controls reject arbitrary getconf executable
aliases, nested/prefix-look-alike paths, and a test runtime replacing
the observed gate shell. The actual shell must still resolve to the
same executable after test subprocesses.

The admitted OCI path, already proved on both native architectures,
has no changed runtime, source probe, package identity, or privilege
envelope. Ordinary CI is still required.

## Remaining frozen oracle acceptance

The live aggregate still runs the unchanged
`test_qualification_image.py` and `test_check_sharded_record.py`.
Separate migration must preserve:

- Exact prior single-record corpus 93 (29 compatibility, 64 strict)
  in test harness blob ba2acec865b6ea328f3f77dd58160b3e2b97bd94,
  including typed malformed/overflow/duplicate and actual real
  file/symlink/CLI/env/lexical path contracts.
- Exact structured-primary sharded corpus 51 synthetic + 6 actual
  artifact controls (harness blob 88199247564ca65df059dea16c4fd69fb7a19d5e);
  exercise full existing fixture construction and strict receipt type,
  architecture, hidden path, stale/cached run, duplicate/missing and
  presentation independence. The distinct historical 49-row shadow is
  retained as evidence, not a reason to reimpose log-text authority.
- Actual image save/load/atomic failure and missing-tar controls, all
  five package-lock mutation and four locked-installer controls from
  `test_qualification_image.py`; add owned-child interruption controls
  with actual partial temporary output, cleanup and bounded reap.
  Do not execute actual APK mutation in tests: use the existing fake
  installer/state fixture only.

Implement maintained native XSH controls against real selected helpers
and current artifact copies; independently replay original oracle
contracts before changing CI and deleting any frozen Python entrypoint.
No TLS/drift fixture removal is part of this work.

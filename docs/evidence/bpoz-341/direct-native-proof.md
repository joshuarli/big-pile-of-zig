# BPOZ-341 exact native direct-host qualification

Source `c61a2e2dd774bc3161dc2aef2669fae52d0cd89e`, tree `bf82d3f3532845b0b77e526779554a6e90333cd6`. Proof trigger
`6717f577d3762761e829f7365834e082359cea62` differs from inert `78beae2bd9a30980987455e4d74e8491a56211dd` only in the unique push
trigger. [Run 52585715951](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52585715951)
ran one native disposable qualifier per architecture. Both actual
original isolation envelopes and the direct caller gates passed. No
additional native package matrix, no new capability or privilege
envelope, no host modification, no retries.

The actual clean candidate source/tree, runtime lock, image identity
lock and Dockerfile are authenticated in both source logs:

- Consumer runtime lock: `a9d782daf26983fc5f0e0943ea8f48830d4e8004fcca6fea136f08d9ea63f2d3`.
- Immutable image donor identity lock: `c3d646c6359a577c838a1d68677b7ebabb84ce55a259f3b3984ccd7ba662ae53`.
- Dockerfile SHA-256: `9729bafebb8e7a47f609a3ebbcaf6c93f3d2bea2a8c0b2df5e9689bec6d2d80e`.
- Exact 12,550-byte Buildlib bootstrap: `414f5b44ba6c546fa7b5490f00bda1b2198b6ea308f6e2005bf01531ba4fd3ad`.
- Retained 4,950-byte proof shell SHA-256 `9f575589df95a22ca5106432f9ef6ac2dd351af0c11257c0b357322a355c501f`.

The original immutable OCI admission (including 70 signed package
identity records and actual CPython/loader donor digests) preceded the
original outer isolation probe. The gate then explicitly unset the
embedded-runtime selector and used its direct route with an absent
scratch runtime cache, preseeded using the already authenticated
published executable from the image outside isolation. The actual
direct gate verified the resolved digest-named executable; the fresh
and relocated isolation gate ran with that path. The warm acquisition
had no preseed asset and returned the same digest-named cache
executable; locks matched cold. The original CPython observer was run
only after the direct cold profile completed; it is an independent
legacy oracle and not a selected runtime/fallback.

| Native arch | Job | Build seconds | Direct proof seconds | Actual image ID | Canonical APK inventory SHA-256 | Cold and warm runtime SHA-256 |
| --- | --- | ---: | ---: | --- | --- | --- |
| arm64 | 162713949815 | 121 | 47 | `sha256:45042e7b9666b85aa98d39473707517bebce7291836e2d91fe536764eaf096f7` | `b85ae4221b3c4822eca9e3aec14ed9bf7c4b357e8765c39df13458d56b793744` | `28e7c77a40f9624ab31e4b15704c4dcc5939b017ff0166b2bc49d78f81fa449c` |
| amd64 | 162713949634 | 128 | 43 | `sha256:59585a2058b809abdac7567001f5965d1b1e8e04a226101a0a02d37633d4dfde` | `4aa429ee52030471514621042ff11ac871e484d41a3a988dad0a950531d0ca7d` | `4c98d578490d755316c8922bc7d582004b96dd26af490d204b3b36361b0b016f` |

These are bounded proof times, not performance claims. Independently
downloaded archive bytes matched the API-reported size and digest,
all 27 unique member names per architecture, every ZIP CRC, actual
source/tree, the raw native executed records, exact cold/warm runtime
digests, APK/donor identities, and original isolation output. The actual
aggregate reported one native profile, one pass and zero fail, skip,
unavailable, emulated or cross-compiled on each architecture. The
original outer success and original fresh/relocated isolation success
are both present. The maintained host controls passed on both musl
architectures.

| Arch | Artifact ID | Bytes | ZIP SHA-256 |
| --- | ---: | ---: | --- |
| arm64 | 18173135236 | 13209 | `cf4b7aebfb546c464b1a8d511955702f95d3f2da3c6fb5a4502bd8c65058582a` |
| amd64 | 18171412675 | 13211 | `a28363d897f98488e58ea2c0179ffe57847724f4fbc1587ddd7c2bed558fade6` |

The legacy, cold direct actual results record, and warm direct capability
records agree exactly on stable fields: Linux 7.0.0-1024-azure, the
target ABI, 4096-byte filesystem blocks, musl and historical ABI marker
1. Dynamic free-block observations are retained, not normalized away:

| Arch | Legacy available blocks | Cold native available blocks | Warm available blocks |
| --- | ---: | ---: | ---: |
| arm64 | 25911355 | 25923442 | 25911352 |
| amd64 | 20745767 | 20757805 | 20745764 |

Local glibc 2.41 proof remains a nonshipping direct-host capability
control, not a glibc release allowance or native glibc isolation claim.
Frozen Python control suite retirement is a separate tranche; no such
tests deleted or replaced by this proof. Ordinary PR checks remain
required.

## Fleet-compatible CI entrypoint

The natural #239 fleet-policy run 52586687400 refused the newly added
multiline shell step as legacy scripting. The real direct gate and native
proof remain unchanged. The CI step now delegates to one existing pinned
launcher call, `scripts/qualification-xsh.sh --host-libc-test`. The launcher
keeps its observing shell alive by capturing the test child status and
exiting with it; the general script exec and runtime-path modes are
unchanged.

The exact one-line invocation under Bash on an initially absent offline
preseeded cache and under dash on the warm cache both returned 0.
Invoking the launcher itself explicitly with Bash and dash also returned
0; the maintained native test checked that its observing shell was not
replaced and resolved to the same executable before and after the child
controls. The exact pinned bootstrap/runtime/lock digests above remained
unchanged, cache identity verified, and the normal direct capability
script and runtime-path modes passed. Extra arguments to both special
modes and a corrupt bootstrap refused. Pinned check, lint, formatting,
and shell syntax passed. No new CI shell block or policy waiver, no
native isolation rerun.

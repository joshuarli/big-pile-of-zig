# BPOZ-331 independently qualified native validator shadows

Both [targeted native jobs](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52440508201)
passed at workflow commit `d7beeb4c5295098b27a6e2f66e1ee3af1e0d69ec`.
The original structured+legacy shadow and structured-primary candidate remain
separate. No gate caller, production pin, main branch or release was changed.

## Result

| Native validator host | Single-record CLI | Legacy structured+log shadow | Structured-primary | Actual CI-envelope rows |
| --- | ---: | ---: | ---: | ---: |
| AMD64 | 93/93 | 49/49 | 57/57 | 23/23 |
| ARM64 | 93/93 | 49/49 | 57/57 | 23/23 |

Every synthetic row passed both Rust reference and native Zig arms. Single
record covers 29 exact legacy controls and 64 strict malformed controls.
The exact sharded primary corpus includes 51 synthetic controls and six
actual-artifact controls, including ignored/misleading/invalid UTF-8 log
presentations and refusal of cached run receipts. The old shadow's exact
legacy log contract is independently preserved.

Both actual CI-envelope runs used the production caller shape
`EXPECTED_REVISION` and `QUALIFICATION_ARCH` environment, no positional
revision. The Python donor, Rust XSH and native ZXSH agreed byte-for-byte in
all 23 actual cases: 19 individual shard records and both sharded validators
against each producer architecture. The original native-producer artifact
18025862894 was verified, never mutated; mutation controls use copies.
The two target jobs' actual caller receipt is byte-identical
(`ddb7ab02af24e8cc57e572bbf01067e43dd04e450ea6f380ecf4de31872b9225`).
All three validator lanes recorded 666 subprocess invocations per host.

## Exact source and scope

- XSH single checker `c63ed7fd57f110ed39cfd6ab565a1d5a1237b3e1`,
  shared payload `b5b9ca7c630787a8087bd8416c14202d3a6f3837`;
  legacy shadow `aba137eef776cb8704289c59a10c4c4daa4b2e50`;
  primary `de301c7ccc1532cc8a95b3f2e64afc11f7997dc1`.
- The old shadow's Python donor was restored from exact synthetic revision
  `a2b426bd479c844732cbd0cea6003295b67cc973`. The primary donor uses
  exact `300d09d2ef1e769c1df19551d912f1e051de518b` Python blobs
  `cc8d92b02699b26514314e33aa838a7c2c0c2ef7` and
  `10a53993fbe46647650caa689ef6537819d0417e`, matching current main
  at `206614de655095048f04902648684975af17d694`. The registry blob
  `8ac649ad80cec435f4f0a8e494a6420a17ae9b00` is unchanged. Every
  fixture and candidate blob is in the authenticated sources.lock receipts.
- Actual native AMD64 used reference b293 artifact 17962940897, combined
  candidate `4b885ddbf7ac9f9318550e5273f146de05db0b1e` artifact
  18110411735. Actual native ARM64 used reference b293 and exact prior
  candidate `8dbf435a7395f410bd80535aa3b8144b60ff22da` from artifact
  18030941624. Do **not** treat the ARM64 run as qualification of the
  current combined source. ELF native machine and static linkage checked;
  no cross-build or emulation. Both validated inside the pinned native
  qualification OCI image with network disabled.
- The named-stream isolation evidence is limited to the specifically
  independently qualified stronger alternative in prior x86/ARM64
  witnesses. No socketpair semantic-equivalence or later product claim.

## Raw proof and delivery disposition

The raw remote artifacts were downloaded, full ZIP SHA-256 and CRC checked
and the row verdicts independently counted; exact archives are committed
here so expiration cannot erase evidence:

- AMD64 artifact 18111391843: 17,724 bytes,
  SHA-256 `ab3b6ba7a337eace77eb57d8d37aead3f81b4215e877d20c0741d71dd46392d8`,
  [raw archive](native-shadow-amd64.zip).
- ARM64 artifact 18109529952: 18,067 bytes,
  SHA-256 `8d95e51bcc9dfdf541a6d8fc1beb04ac837c73bdeb3c17f54a30c2325e50b8b1`,
  [raw archive](native-shadow-arm64.zip).

[Structured native receipt](native-shadow-receipts.json) includes binary,
source, per-member and invocation identities.

The validator migration is now integration-ready for the tested revision
scope. Caller activation remains held for #198 canonical reference and
the actual final combined ARM64/AMD64 products, as applicable, plus the
bootstrap contract and remaining BPOZ-331 helper migration. Preserve actual
legacy artifacts; don't remove or activate callers before those gates.

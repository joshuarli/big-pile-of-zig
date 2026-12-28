# BPOZ-11 corrected independent oracle proof

Source `0990320b6df3eaca5c725616cfce1813b7347541`; workflow
`f5663ec6b27da27f3c18b3fb75673b1ea588de1d`; run 52241728118.

AMD64 native job 161552520112 fully passed. Original ZIP artifact
18029375766 (7,666,737 bytes; SHA-256
`363e404ed20f49530146920804dfc3e4b508b4c6bc71b32a9048fee707bee706`)
and all 34 manifest files independently verified. Native provider/ACVP/CAVP
65 passed/11 skipped; 4742 passing vector verdicts, 294 explicit skips,
0 failures. Exact pinned static Rust oracle and its 2 named HKDF boundary
tests passed offline, including zero, near/max and beyond-capacity
controls for both SHA256 and SHA512. Strict differential and independent
artifact comparison 3611/3611, zero disagreements, byte-identical native
and corrected oracle results SHA-256
`4c590475eb9f4feb29434f8d8d7d74140bfc1b4b539314b4626fd857c558db4c`;
same native results as all earlier attempts. Independent RFC5869 HMAC
controller now reproduces both arms for all 163 HKDF rows.
Vector verdict digest `1a13adda9c2995f53d75cf01f2d7b1a4ec871f73c47fad675d5ecbe926afc52d`.

Pinned static-musl OpenSSL3.6.5 peer built and provided mldsa65; actual
TLS suites passed 1087/1102 (15 skips), 28/29 interoperability (one skip)
and 10/10 fixture tests, all six required explicit Ed25519 and ML-DSA
interoperability cases. Timing HELD on shared hosted runner; neither a
side-channel proof nor owner sign-off.

ARM64 native job 161552520342 fully passed. Original ZIP artifact
18029482037 (7,983,030 bytes; SHA-256
`b39acef8b9fc30ce348d6a5a347a1217ab24cb5a6304d5a4dfc8a6e77691d7c6`)
and all 34 manifest files independently verified. Native provider/ACVP/CAVP
72 passed/4 explicit skips; same 4742 +294 vector verdicts, both HKDF
boundary tests and strict value comparison 3611/3611 passed. Exact four
raw wires (input protocol, native results, independent oracle results,
vector verdicts) and independent HKDF logs match AMD64 byte-for-byte.
Actual native pinned OpenSSL/TLS peer tests likewise all fully passed
(1087/15 skips, 28/1 skip, 10/10; six explicit interoperabilities). Current main/compiled TLS dependency closure and QA
image have drifted from the frozen base1911; this exact qualification
supports that base's implementation, not a claim of an identical
unmeasured current product. Follow with one exact rebased test-only proof
on merged main0c0ffc27 and current pinned QA inputs.

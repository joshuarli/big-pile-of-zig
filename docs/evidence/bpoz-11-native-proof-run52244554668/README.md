# Current-source BPOZ-11 native proof

Frozen main `0c0ffc27324aa0c93fc170335646b64cdd4d8862`; exact
test-only rebased source `479b395fc1384c5102c60571e0ad18a6bce42f1c`;
one-off workflow `e6cfdb4514e4135a3e49316189db78746b3ddb70`;
run 52244554668. The source changes only eight qualification,
test and evidence files, no native provider changes. The proof includes
the newer current-pinned QA image and changed shared stdx/build closure,
and uses bundled Zig0.17.1 and pinned musl native Rust/Cargo/LLVM/mold.

AMD64 job161561494857 **all gates pass**. Original ZIP artifact
18029357489 (7,670,851 bytes; SHA-256
`912f0f0dea4b83a3a7a66414d264b55317c0d8b85c9bedcab78c9420bac59fc2`)
and all 35 manifest contents independently verified. Native primitive
ACVP/CAVP and tests 65 pass, 11 explicit skip, 0 fail; vector verdicts
4742 pass, 294 explicit skips, 0 fail. Both statically verified native
Rust oracle test controls passed, 3611/3611 independent Graviola
differential rows byte-identical. The four raw input/result/verdict
SHA-256 values match previous fully green exact dual-native proof
52241728118, verified in workflow and independently from raw ZIP.
Independent RFC5869 HMAC expansion again matches both arms' 163 HKDF
values.

Pinned static-musl OpenSSL3.6.5 peer built and verified, mldsa65
available; native TLS1087 pass/15 skip, interoperability28 pass/1 skip,
fixture10 pass, all six required Ed25519/ML-DSA explicit client/server
interoperability controls. Exact raw result receipts preserved separately
from main.

ARM64 job161561494348 **all gates pass**. Original ZIP artifact
18030357381 (7,985,877 bytes; SHA-256
`36e1e13f1cd745b599d7d2fc34d9a2f95e7794fca3c2eab20013a49fcafc3e4d`)
and all 35 manifest contents independently verified. Native crypto/ACVP/CAVP
72 passed/4 explicit skips; exactly 4742 +294 vector verdicts, oracle
boundary tests2/2 and differential3611/3611. Exact all four raw
input/native/oracle/vector wires byte-identical with current AMD64 and
the prior passing dual-native proof. Independent HMAC HKDF result logs
also byte-identical. Pinned static OpenSSL3.6.5 peer actual TLS passed
1087/15 explicit skips, interoperability28/1 skip, fixtures10/10,
all six explicit Ed25519/ML-DSA interop tests. Both native jobs completed
successfully, no CI waivers or skipped mandatory gate. Quiet native timing and explicit owner production signoff
remain held; no constant-time/security proof or blanket release claim.

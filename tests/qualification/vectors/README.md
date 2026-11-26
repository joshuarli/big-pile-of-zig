# Qualification vectors

`wycheproof/` is a verbatim subset of
`https://github.com/C2SP/wycheproof` at
`65ca494727a52944c204441c860b039e6786b99b` (2026-11-11), path prefix
`testvectors_v1/`. Files are named after the primitive they exercise:
X25519, P-256 and P-384 ECDH, ECDSA P-256/SHA-256, ECDSA P-384/SHA-384,
Ed25519, RSA PKCS#1 v1.5 verify (2048/SHA-256, 3072/SHA-384,
4096/SHA-512), RSA-PSS verify (2048/SHA-256, 3072/SHA-256,
4096/SHA-384, each with MGF1 hash equal to the message hash and salt
length equal to the digest), AES-GCM, ChaCha20-Poly1305, HKDF SHA-256
and SHA-512, and ML-KEM-768 key generation from seeds. The hybrid
X25519/ML-KEM-768 construction is covered by the graviola differential,
because Wycheproof publishes component vectors rather than TLS hybrid
key shares.

`cavp/sha2/` is a subset of `https://github.com/ctz/cavp` (line endings normalized to LF) at
`0220357e399badc6e9b87e237c428463a00d0992`, path prefix `sha2/`.
Wycheproof publishes no SHA-2 file, so SHA-256/384/512 use the CAVS
11.0 short-message vectors instead. The `cavp` repository ships no
license file; these are government-generated test data.

Vector conversion (`tools/qualification/convert_vectors.py`) records the
source file and test case id on every generated line. A vector with the
Wycheproof result `acceptable` is excluded from the pass criterion and
counted as a skip; it is never counted as a pass.

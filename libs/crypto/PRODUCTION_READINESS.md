# Production readiness

Crypto primitives for Zig with a native or libcrypto backend. Incubating: the
API is unstable, there is no tag, and nothing here is ready to depend on.

This page answers one question: what does the package actually do, and what
proves it? Claims bind to committed tests and vectors. A later commit inherits
nothing automatically.

## The claim

The libcrypto backends are the production path. `native` is for development and
iteration: no independent security review exists. AES-128-GCM, AES-256-GCM,
and ChaCha20-Poly1305 on aarch64 Linux use stitched kernels (#12, #17).

`-Dcrypto-approved-only=true` is an algorithm policy. It is not a FIPS 140-3
validation claim. Signature verification, key-path code above the primitive, and
all randomness run outside the linked module.

## What works, and the evidence

| Surface                                     | Status                          | Evidence                                                                                                                                                                                                                                                                                                                                                                                                              |
| ------------------------------------------- | ------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| AES-128-GCM, AES-256-GCM, ChaCha20-Poly1305 | Proven                          | NIST CAVP AES-GCM blocks and the RFC 8439 §2.8.2 example on all five lanes. A flipped tag returns `AuthenticationFailed` and zeroes the output. `src/fixtures/aead.txtar`, `src/aead_conformance_tests.zig`                                                                                                                                                                                                           |
| X25519                                      | Proven                          | RFC 7748 §5.2 and §6.1 vectors, Wycheproof tcId 1, and low-order rejection. `src/backend/primitive_tests.zig`                                                                                                                                                                                                                                                                                                         |
| P-256 and P-384 ECDH                        | Proven                          | Wycheproof tcId 1 shared secrets on the libcrypto lanes, off-curve and identity rejection, and a native/libcrypto differential. `src/backend/primitive_tests.zig`, `src/backend/libcrypto_primitive_tests.zig`                                                                                                                                                                                                        |
| ECDSA P-256 and P-384                       | Proven for the seam             | Deterministic and random signing round-trip and verify, native/libcrypto differential. No RFC 6979 known-answer vector is committed. `src/backend/native.zig`, `src/backend/libcrypto_primitive_tests.zig`                                                                                                                                                                                                            |
| Ed25519                                     | Partial                         | Raw-seed sign and verify plus the RFC 8032 §7.1 TEST 1 vector exist as `backend_native.ed25519`. The `crypto.sign` facade does not advertise the scheme. `src/backend/native.zig`                                                                                                                                                                                                                                     |
| ML-KEM-768 and ML-KEM-1024                  | Proven for the native primitive | NIST ACVP key generation, encapsulation, and decapsulation for both sets, including the FIPS 203 §7.3 implicit-rejection path. The ACVP cases call the std primitive directly; the facade has a native/OpenSSL differential and a cross-backend contract test. `src/fixtures/mlkem_acvp.txtar`, `src/backend/native_mlkem_acvp_tests.zig`, `src/backend/native_mlkem_tests.zig`, `src/backend/kem_contract_tests.zig` |
| ML-DSA-44, ML-DSA-65, ML-DSA-87             | Partial                         | One valid and one invalid ACVP verification vector per set, with the vector's context, through `std.crypto.sign.mldsa`. The facade is empty-context only (#13). Signing hedges, so no byte-exact ACVP sigGen evidence. `src/fixtures/mldsa_acvp.txtar`, `src/backend/native_mldsa_acvp_tests.zig`                                                                                                                     |
| SHA-256 and SHA-384                         | Proven                          | 19 NIST CAVP byte-oriented vectors, plus a differential against `std.crypto.hash.sha2` for lengths 0..300, 4 KiB, and 64 KiB, split updates, copy semantics, and HMAC/HKDF. `src/fixtures/sha2_cavp.txtar`, `src/sha2_conformance_tests.zig`, `src/backend/primitive_tests.zig`                                                                                                                                       |
| Native DER and PEM key loaders              | Partial                         | The loaders run under the Zig fuzzer with the valid fixtures as corpus. A 100,000-run pass produced no panic. `src/backend/native_fuzz_tests.zig`                                                                                                                                                                                                                                                                     |
| Entropy                                     | Partial                         | The OS CSPRNG through `arc4random_buf` or `getrandom`, with a panic on failure. No statistical test. `src/entropy.zig`                                                                                                                                                                                                                                                                                                |
| RSA                                         | Not supported on native         | Libcrypto only. #10                                                                                                                                                                                                                                                                                                                                                                                                   |
| Encrypted PEM                               | Not supported on native         | Libcrypto only. #9                                                                                                                                                                                                                                                                                                                                                                                                    |
| Native AES-GCM performance                  | Partial                         | AES-128 and AES-256 on aarch64 Linux with AES and PMULL use the stitched 4x kernel. AES-256 runs 884 ns seal and 847 ns open at 4 KiB against 3430 ns and 3494 ns before, and 3140 ns seal and 2983 ns open at 16 KiB against 12888 ns and 13100 ns (3.9-4.4x). ChaCha20-Poly1305 remains on the std composition. #12                                                                                                 |
| Native PQC performance                      | Partial                         | ML-KEM-768 keygen/encapsulate/decapsulate: 25/25/41 us native against 145/14/18 OpenSSL; ML-KEM-1024: 37/38/61 against 34/15/23. ML-DSA-65 sign/verify: 276/66 us against 580/128. `just bench`, 8 iterations. No optimization applied. #18                                                                                                                                                                           |
| Native AES key schedule                     | Proven                          | The aarch64 path uses the AWS-LC hardware schedule without secret-indexed table lookups. FIPS 197 Appendix A.1 and A.3 round keys and block vectors pass. `src/aes_gcm_armv8.S`, `src/aes_gcm_armv8.zig`. #15                                                                                                                                                                                                         |
| Independent security review                 | None                            | No third-party review of the native backend exists.                                                                                                                                                                                                                                                                                                                                                                   |

## Running the evidence

`just ci` runs the native suite, both OpenSSL lines, AWS-LC, BoringSSL, and the
lint. `just bench` measures the primitives, `just bench-smoke` proves the suite
builds and runs, and `just fuzz LIMIT` drives the built-in fuzzer.

## Open gaps

- Native RSA-PSS and PKCS#1 v1.5: #10.
- Native encrypted PEM: #9.
- FIPS 204 context strings in the facade: #13.
- Native AEAD on x86_64: #12, #17.

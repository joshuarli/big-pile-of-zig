# Changelog

All notable changes to crypto are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- `crypto.kem` supports ML-KEM-1024 on the native backend, the second FIPS 203
  parameter set. Key generation, encapsulation, and decapsulation match the
  NIST ACVP vectors.
- The provider seam extracted from `tls`: AEAD, X25519, P-256, P-384, signing,
  ML-KEM, SHA-2, ECDSA, and entropy, with `native`, OpenSSL, AWS-LC, and
  BoringSSL backends behind one interface and a build-time family selection.
- ML-DSA verification: `crypto.mldsa.verify` checks FIPS 204 pure-mode signatures
  (empty context) for ML-DSA-44, ML-DSA-65, and ML-DSA-87 from raw public-key
  bytes on every backend, and `crypto.mldsa.supports` reports header-backed
  availability.
- ML-DSA signing: `crypto.mldsa.sign` signs FIPS 204 pure-mode messages (empty
  context) from a 32-byte seed (`crypto.mldsa.seed_len`) for all three sets,
  and `crypto.mldsa.supportsSign` reports header-backed availability. Every
  backend hedges: the libcrypto backends use the provider RNG, and native
  draws its noise from the entropy seam.

### Changed

- `crypto.kem.freeKey` takes a pointer to the handle, so it wipes the native
  seed and frees the libcrypto key through one call.
- `crypto.kem.kemPublic` and `kemDecapsulate` take the private-key handle by
  pointer, so neither copies the native seed.
- Native AES-128-GCM and AES-256-GCM seal and open use the stitched AES/PMULL
  kernel on supported aarch64 Linux targets; other targets retain the existing
  path.

### Fixed

- Native aarch64 AES-128 key expansion now uses hardware instructions instead
  of secret-indexed S-box lookups (#15).
- Native Linux builds without libc use the kernel `getrandom` syscall for entropy.
- `crypto.supportsParameterSet` on an approved-only build now reports both
  ML-KEM parameter sets as supported on the libcrypto backends, because the
  predicate answers about the primitive (approved by FIPS 203) and not about
  hybrid composition.

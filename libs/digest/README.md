# digest

Hashes and password hashes for XSH. The library owns no runtime, keeps no
global state, and has no first-party dependencies: callers supply the allocator
and `std.Io` that password hashing needs.

## Contract

- `hash` covers MD5, SHA-1, SHA-224/256/384/512, SHA3-224/256/384/512,
  SHAKE128/256, BLAKE2b-512, BLAKE3 and SM3. `hash.Algorithm.hashAlloc`
  allocates the digest; XOFs take the caller's output length.
- `checksum` covers XSH's numeric checksums: POSIX `cksum` (`crc`), CRC-32
  (`crc32`, `crc32b`), CRC-32C (`crc32c`), BSD `sum` and System V `sum`.
- `crypt` covers MD5-crypt (`$1$`), SHA-256-crypt (`$5$`), SHA-512-crypt
  (`$6$`) and traditional DES-crypt. `crypt.hashPassword` uses an explicit
  salt and XSH's 5000 default SHA-crypt rounds. `crypt.verify` checks all
  four formats; `crypt.verifyXsh` checks only the three XSH checks.
- Fixed hashes come from the pinned Zig 0.17.1 `std.crypto`. SM3 is the
  unmodified `deatil/zig-sm3` snapshot at its pinned commit. The crypt schemes
  are ported from `jcollie/zig-passlib` at its pinned commit; the DES block
  primitive std.crypto leaves out is `src/des_core.zig`.

## Tests

`./zig build test-unit -Dmodule=digest` runs the module vectors, passlib's
known-answer table for the four crypt schemes, and the recorded XSH cases.
The hash cases are the 19 BPOZ-28 cases under `tests/xsh-contract/digest`;
the crypt cases are under `tests/xsh/digest-crypto` and are replayed with
`./scripts/xsh-oracle.sh check <case-dir>` against XSH `88c37ad`.

## Differences from XSH

- XSH's `applet.hash_password` draws a random salt. This library never draws
  one; the caller passes the salt, so hashing is deterministic and testable.
- XSH's `applet.verify_password` refuses DES hashes (`try_crypt` handles only
  `$1$`, `$5$` and `$6$`). `crypt.verifyXsh` reproduces that boundary, while
  `crypt.verify` also checks legacy DES hashes stored in `/etc/shadow`.
- passlib's SHA-crypt parser rejects out-of-range or zero-padded rounds in a
  full hash; XSH clamps them. Schemes here follow passlib. Configuration
  strings without a checksum are rejected by `verify`, as in XSH.
- XSH's BLAKE2b and SHAKE lengths are chosen by the caller. `hash.hashAlloc`
  takes an explicit length for XOFs and always returns 64 bytes for
  BLAKE2b-512, matching XSH's default.
- The donor's `**` array repetition, `std.meta.Int` and struct field
  reflection were ported to Zig 0.17.1 APIs; its `std_crypto_ext` DES import
  was replaced by this library's `des_core.zig`. The algorithms are unchanged.

## Licenses

std.crypto follows the Zig license. `src/sm3.zig` and `LICENSE` are Apache-2.0
(deatil); `src/passlib` is MIT (Jeffrey C. Ollie). See `provenance.json` for
the pinned commits and hashes.

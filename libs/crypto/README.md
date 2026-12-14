# crypto

Crypto primitives for Zig with a native or libcrypto backend behind one interface.

This project is incubating. It is unstable, its API will change, and it is not ready to depend on.

The provider is chosen at build time. `native` uses `std.crypto` and in-tree
primitives and needs no headers or library. `auto` detects OpenSSL, AWS-LC, or
BoringSSL from the selected headers, and `openssl`, `aws-lc`, and `boringssl`
name a family explicitly. The default is `native`.

**The `native` backend is for development and iteration, not production.** It
has no independent security review. AEAD on aarch64 Linux uses stitched kernels;
other targets keep a slower composition. Production builds should select
`-Dcrypto=openssl` or `-Dcrypto=aws-lc`.

## Install

```sh
zig fetch --save git+https://github.com/baskingspot/crypto
```

```zig
const crypto = b.dependency("crypto", .{
    .target = target,
    .optimize = optimize,
    .crypto = .auto,
});
exe.root_module.addImport("crypto", crypto.module("crypto"));
```

`auto` detects OpenSSL, AWS-LC, or BoringSSL from the selected headers. Name
`.openssl` or `.aws-lc` to pin the family. An explicit libcrypto backend needs
`pkg-config` and the library's headers and library on the search path. The
devshell provides all three families.

## Surface

- `aead`: AES-128-GCM, AES-256-GCM, and ChaCha20-Poly1305 over a keyed context,
  with caller-supplied nonce, associated data, and a distinct argument-error set
  from authentication failure. A failed open clears the whole output slice.
- `x25519`, `p256`, `p384`: key agreement.
- `sign`: private-key loading, signing, and certificate key pairing.
- `kem`: ML-KEM parameter sets.
- `sha2`: SHA-256 and SHA-384 over the selected backend.
- `ecdsa`: the deterministic-nonce implementation the provider signs through
  and in-tree verifiers use.
- `entropy`: the OS CSPRNG used by the key generators.
- `Backend`, `active`, `approved_only`, and the `supports*` predicates.

## Work on it

`nix develop` provides the toolchain. `just ci` runs what CI runs, and
`just test-aws-lc` and `just test-openssl` run the unit suite against a family.
`just bench` measures the primitives, and `just fuzz LIMIT` fuzzes the native
key loaders with the built-in runner.

## License

MIT. See `LICENSE`. The aarch64 AES-GCM assembly carries the AWS-LC notices in `THIRD_PARTY_NOTICES.md`.

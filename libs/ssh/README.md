# ssh

Native SSH transport for XSH, ported from `cataggar/sshz` at
`fd8b35288b68dcc911408e2ecaa63b1de96fe432` (MIT). The snapshot is recorded in
`provenance.json`; the `.donor` marker names the exact import.

The library is a Sans-I/O state machine: an embedder owns the byte stream, the
clock, and every policy callback. It does not open sockets, spawn programs, or
link a C library.

## Transport contract

- Key exchange: `mlkem768x25519-sha256` (hybrid ML-KEM-768 + X25519) and
  `curve25519-sha256` with its `@libssh.org` alias. No finite-field, P-256,
  P-384, or ML-KEM-1024 exchange is enabled.
- Host keys: `ssh-ed25519` only. The client requests a `CheckHostKey` decision,
  and no trust-on-first-use happens inside the transport.
- Ciphers: `aes256-gcm@openssh.com`, `chacha20-poly1305@openssh.com`, and
  `aes128-gcm@openssh.com`. AES-CTR and non-AEAD MACs are disabled at compile
  time; negotiation fails closed on any other name.
- Strict key exchange is mandatory. A peer that does not send the role's
  `kex-strict-c-v00@openssh.com` / `kex-strict-s-v00@openssh.com` marker is
  refused with `AlgorithmNegotiationFailed`, at initial exchange and at rekey.
- Rekey thresholds: 1 GiB encrypted bytes or 2^30 packets per direction. A
  caller-supplied monotonic tick duration may add a time threshold. At rekey,
  the exact host-key blob is compared with the initially accepted identity and
  the host-key signature is verified over the new exchange hash. A changed key
  fails with `HostKeyChanged`.
- Compression is `none`. `zlib@openssh.com` is not offered, not accepted, and
  no zlib headers, bindings, or static library are linked.
- Authentication uses an explicit unencrypted OpenSSH Ed25519 private key; the
  transport does not choose a key, prompt for a passphrase, or replay a command.

## Differences from XSH

- Agent signing and OpenSSH private-key parsing for other key types live in a
  separate lane (BPOZ-68). This transport accepts key bytes from its embedder
  and does not talk to an agent socket.
- `known_hosts` parsing is available as a pure matcher, but file admission,
  permission checks, hashed records, and `@revoked` handling belong to BPOZ-69.
  The transport only compares the raw host-key blob the embedder accepted.
- Password and keyboard-interactive authentication are rejected, as are PTY,
  SFTP, forwarding, X11, and `ProxyCommand`.
- Command submission, not-submitted versus submitted state, uncertainty
  poisoning, and bounded capture are BPOZ-70; this package stops at the
  channel/session transport.
- The donor's compile-time algorithm options, ML-DSA/ECDSA/RSA suites, delayed
  zlib, and permissive strict-KEX negotiation were removed rather than kept as
  inactive compatibility paths.

## Tests

```
./zig build test-unit -Dmodule=ssh
cd libs/ssh && ../../zig build test-openssh-peer
```

The unit selection registers the transport, policy, malformed-input, and
receive-completion suites. The OpenSSH lane starts a loopback `sshd` with the
XSH algorithm subset and completes a real strict handshake; it skips with an
explicit message only when `/usr/sbin/sshd` or `/usr/bin/ssh-keygen` is absent.

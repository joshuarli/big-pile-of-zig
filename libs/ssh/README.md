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
- Strict key exchange is mandatory at the first exchange. A peer that does not
  send the role's `kex-strict-c-v00@openssh.com` /
  `kex-strict-s-v00@openssh.com` marker is refused with
  `AlgorithmNegotiationFailed`. Once established, strict KEX is a property of
  the whole connection: later exchanges ignore marker presence or absence and
  keep strict KEX active. OpenSSH omits those markers from its rekey proposal,
  so rekeys with independent peers work without relaxing the initial check.
- Rekey thresholds: 1 GiB encrypted bytes or 2^30 packets per direction. A
  caller-supplied monotonic tick duration may add a time threshold. At rekey,
  the exact host-key blob is compared with the initially accepted identity and
  the host-key signature is verified over the new exchange hash. A changed key
  fails with `HostKeyChanged`.
- Compression is `none`. `zlib@openssh.com` is not offered, not accepted, and
  no zlib headers, bindings, or static library are linked.
- Authentication uses an explicit unencrypted OpenSSH Ed25519 private key or a
  signer backed by one requested agent identity. The transport never reads an
  environment variable, prompts for a passphrase, or replays a command.

## Identity admission and agent signing

`key_file.load` is the file-admission boundary: it opens the path without
blocking on a FIFO, refuses a file whose group or other permission bits are
set, refuses a non-regular file or one over 64 KiB, and parses only an
unencrypted OpenSSH Ed25519 key. The parser and the agent wire codec are
ported from `LilithSemi/zurl` at `05e334d0dce80cd3e7ce0ca0a8392b79f746da93`
(Apache-2.0; snapshot under `donor/zurl`).

`AgentClient` connects to a socket path the caller supplies and selects one
identity by its explicit `SHA256:` fingerprint. It walks past other keys
instead of picking one, validates every agent reply (including the Ed25519
signature shape), and carries one absolute deadline through the connect and
all exchanges. `userauth.validateIdentity` admits exactly one of a key file
or an agent plus fingerprint; `userauth.transportDeadlines` derives the
transport phase limits from the same duration. Either source becomes a
`signer.Signer`, which `SshzClient.setSigner` uses to build the RFC 4252
publickey request.

The agent socket uses POSIX `AF_UNIX` on macOS and Linux; other targets fail
at compile time. Agent identities are `SHA256:` fingerprints of the public key
blob, matching `ssh-keygen -lf`.

## Command execution

`exec` is the per-channel XSH command state machine. One command is active per
session at a time; concurrent use returns `Busy` instead of being serialized.
A request is `not_submitted` until its bytes are framed. From that point a lost
connection, timeout or capture overflow is `submitted` and poisons the
session: no retry or replay is possible on that connection, and later calls
return `Unusable`/`not_submitted`. An explicit `CHANNEL_FAILURE` for the request
is `Rejected`/`not_submitted` and leaves the session usable. `Certainty.wireName`
is XSH's `"not-submitted"` or `"submitted"`. `Capture` enforces `max_output`
(default 16 MiB) independently for stdout and stderr without retaining bytes
past the bound.

Cancellation before framing leaves nothing on the wire. Once framed, one
remote `signal TERM` request is sent, and cleanup waits at most a bounded tick
budget for a server-reported exit before queueing channel close and poisoning
the session. `sendChannelExecRequest`, `sendChannelEnvRequest` and
`sendChannelSignal` frame the RFC 4254 requests on an established manual
session channel; `channelRequestStatus` correlates the reply. Existing channel
window credit and manual read credit provide duplex backpressure.

## Strict host trust

`xsh_trust` is the host-key trust boundary. XSH accepts exactly one of an
explicit `SHA256:` pin or a `known_hosts` file; there is no accept-anything
mode, no default file, no `~/.ssh` lookup and no write-back, so a first contact
that names no key is `unknown` and must be refused by the embedder. The module
is ported from `LilithSemi/zurl` at
`05e334d0dce80cd3e7ce0ca0a8392b79f746da93` (Apache-2.0; snapshot under
`donor/zurl`), with XSH's record admission applied at parse time.

`KnownHosts.parse` validates the whole file before any decision: plain names,
`[host]:port` for ports other than 22, comma lists, `*` and `?` wildcards and
`!` negation are honored case-insensitively; `@revoked` entries outrank any
trusting line; hashed `|1|` names, `@cert-authority` markers, unknown markers,
malformed base64, a declared key type that differs from the blob and empty
patterns are refused. `judge(host, port, blob)` returns `trusted`, `revoked`,
`changed` or `unknown`. `KnownHosts.load` reads an explicit path through a
descriptor with size bounds; `parsePin` and `Trust` provide the fingerprint
alternative and `decideWithDigest` accepts the transport's raw digest.

The recorded XSH observations under `tests/xsh-contract/ssh` cover entry
admission, the trust-option choice and fingerprint spelling; the match,
revocation and wildcard cases are ported from XSH's `known_hosts.rs` tests.

## Differences from XSH

- `xsh_trust` bounds a file at 1 MiB, a line at 8 KiB, a pattern list at 64
  entries and a pattern at 16 wildcards, where XSH's reader is unbounded. A
  file over a bound is refused rather than truncated.
- XSH declares the key type by comparing a length-prefixed string in the blob;
  this module does the same and does not reject key types the transport cannot
  use, so an ECDSA record still marks its endpoint as `changed` for an Ed25519
  peer.
- XSH prints fingerprints as unpadded `SHA256:` base64. The transport's
  `HostKeyInfo.fingerprintStr` uses padded base64; use `xsh_trust.parsePin`
  with `decideWithDigest` for XSH's spelling.
- `KnownHosts.load` follows a symlink in the supplied path as XSH's file read
  does, but reads through the opened descriptor after checking that it is a
  regular file. It uses POSIX descriptor calls and is supported on macOS and
  Linux only. `known_hosts` is not a secret, so no ownership or permission
  check is applied to it; key files still have those checks in `key_file`.
- All XSH trust failures map to one `TrustMaterial` option error at the module
  boundary; the Zig error set names the specific refusal so a caller can
  report it without parsing text.

- The agent client uses one absolute deadline for connect and every exchange,
  and reads a socket path only from its caller. XSH also applies a separate
  per-read idle timeout and an interrupt callback; neither is exposed here.
- The key-file admission check refuses group- or other-readable files
  regardless of owner. XSH applies that rule only when the caller owns the
  file; the stricter rule here cannot read another user's key by accident.
- The transport exposes `CheckHostKey` and compares the raw host-key blob the
  embedder accepted; it does not open a trust file or decide trust on its own.
- Password and keyboard-interactive authentication are rejected, as are PTY,
  SFTP, forwarding, X11, and `ProxyCommand`.
- `exec` is a sans-I/O classifier, not a command driver: the embedder owns the
  transport pump, monotonic clock, `stdin` and output files, signal delivery,
  and the decision to open a new session for reconciliation. It does not start
  a thread or perform I/O.
- Cancellation cleanup is measured in caller-supplied `tick` units with a
  default budget of 2,000 (two seconds at 1 ms/tick), not wall-clock time.
- The library does not interpret the command string or build it from argv;
  a NUL byte is refused before framing as in XSH.
- The donor's compile-time algorithm options, ML-DSA/ECDSA/RSA suites, delayed
  zlib, and permissive strict-KEX negotiation were removed rather than kept as
  inactive compatibility paths.

## Tests

```
./zig build test-unit -Dmodule=ssh
./zig build fuzz -Dmodule=ssh
./zig build --build-file libs/ssh/build.zig test-rekey-peers
./zig build --build-file libs/ssh/build.zig test-key-parser-safety
cd libs/ssh && ../../zig build test-openssh-peer
```

The unit selection registers the transport, policy, malformed-input, and
receive-completion suites, including the initial strict-KEX refusal and the
rekey case whose peer proposal has no markers. The OpenSSH lane starts a
loopback `sshd` with the XSH algorithm subset and completes a real strict
handshake; it skips with an explicit message only when `/usr/sbin/sshd` or
`/usr/bin/ssh-keygen` is absent.

`test-rekey-peers` starts the pinned OpenSSH 10.2 and Dropbear 2025.88 images
and drives client- and peer-initiated rekeys with a command channel busy. The
Dropbear peer-initiated case uses the same pinned source built with
`KEX_REKEY_DATA=65536`, because the stock build fixes that threshold at 1 GiB.
`test-key-parser-safety` runs the private-key parser suite in Debug and
ReleaseSafe; the parser's per-algorithm validation frames keep composite-key
stack use out of an Ed25519-only caller's path.

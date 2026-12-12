# Production readiness

This page answers one question: what does tls actually do, and what proves it?

It is not a release note and not a roadmap. Tags through v0.4.4 exist, but the
API is not frozen. The claims below bind to the commits that produced their
evidence; a later commit inherits nothing automatically.

## The claim

`tls` is in production use as a Sans-I/O TLS 1.3 engine, with a narrow
client-only TLS 1.2 path added for the campaign (BPOZ-59). The last qualified
candidate is `8814f1e55642a7ce73841779ca0b25e530d31ef8`. It passed the
conformance, consumer, resource, and recovery gates, and two downstream
consumers run it. The TLS 1.2 addition is not part of that qualification.

Qualification is per commit and per profile. It does not travel to a later
commit because the branch moved.

**Warning: the default `native` backend is for development and iteration. It is
not yet for production use.** No performance measurement against libcrypto or
independent security review exists for native. Production builds must select
`-Dcrypto=openssl` or `-Dcrypto=aws-lc`.

Native does not support RSA signing, encrypted PEM, or ML-KEM-1024. A native
server needs an ECDSA P-256 or P-384 credential. Native loads Ed25519 keys and
verifies Ed25519 chain signatures, but it does not support Ed25519 CertificateVerify.

## What works, and how it is known

| Surface | Status | What the status rests on |
|---|---|---|
| TLS 1.3 handshake, client and server | Proven | In-memory handshakes and OpenSSL interop in both directions, in CI |
| Record layer, framing, alerts, `close_notify` | Proven | RFC 8446 §5 tests, fuzz targets, and tlsfuzzer |
| Certificate chains, hostname verification, leaf policy | Proven | Chain and policy tests, name-constraint fixtures, and TLS-Anvil |
| ML-DSA authentication (#245) | Partial | Certificate-chain signatures: ML-DSA-44/65/87 AlgorithmIdentifiers parse, map to `mldsa44/65/87`, and verify through `crypto.mldsa.verify` on native, OpenSSL, AWS-LC, and BoringSSL. `signature_algorithms_cert` advertises the sets the backend can verify. A client completes an in-memory handshake against an OpenSSL-issued ML-DSA-65 root over an ECDSA leaf, and a flipped signature byte returns `CertificateSignatureInvalid`. ML-DSA CertificateVerify, ML-DSA server credentials, and interop against a peer that presents an ML-DSA chain remain unimplemented |
| AES-128-GCM, AES-256-GCM, ChaCha20-Poly1305 | Proven | Record tests and OpenSSL interop for each |
| Default `native` crypto backend | Partial | ECDH, ECDSA, ML-KEM-768, RSA PKCS#1 v1.5 and RSA-PSS chain verification, and RSA-PSS CertificateVerify match libcrypto. Native client/server examples exchange application data in memory and over TCP. The in-memory server loads its P-256 key from a PKCS#8 PEM file. Native loads unencrypted P-256/P-384 PKCS#8 and SEC1 keys from PEM and DER, and Ed25519 seeds from PKCS#8. Native/OpenSSL tests cover verified chains, hostname rejection, untrusted anchors, RSA-signed ECDSA chains, RSA-PSS-signed RSA chains, RSA-PSS CertificateVerify with SHA-256/384/512, P-384 ECDH, P-384 CertificateVerify, and `x25519_mlkem768`. Captured Google, Cloudflare, and example.com chains verify through their RSA issuer roots. All 777 RSA PKCS#1 v1.5 and 428 RSA-PSS Wycheproof cases match the expected results. Captured signatures match libcrypto on acceptance and tamper rejection. Both excluded capabilities have wire-level failure controls. Native ECDH and ECDSA reject malformed P-256 and P-384 points. A foreign ServerHello with those points receives an exact `illegal_parameter` alert. ML-KEM-1024, RSA signing, and encrypted PEM remain unsupported. A native TLS-Anvil client run disabled all 65 RFC 8446 cases after feature extraction failed to detect TLS 1.3. No native TLS-Anvil mutation result exists |
| X25519 and P-256 key exchange | Proven | Handshake tests and OpenSSL interop |
| P-384 key exchange | Proven, opt-in | Bidirectional OpenSSL interop on every non-FIPS libcrypto backend. Native adds client-side OpenSSL interop to its primitive differential evidence |
| RFC 10024 hybrid groups | Proven, opt-in | Provider-backed ML-KEM on OpenSSL, AWS-LC, and BoringSSL; OpenSSL interop and the upstream tlsfuzzer matrix. Native ML-KEM-768 adds client-side OpenSSL negotiation and classical fallback to its key-exchange differentials and server-side upstream tlsfuzzer coverage |
| KeyUpdate | Proven | Both directions and both roles, with a flood bound |
| HelloRetryRequest | Proven | Both roles in memory and in TLS-Anvil; forced-HRR OpenSSL interop is not gated |
| Session resumption | Partial | The engine side is proven; persistence, expiry, rotation, replay, and SNI partitioning are yours |
| 0-RTT early data | Partial | Offer, accept, and reject are proven; accept is gated on the RFC 8446 §4.2.10 exact-suite, ALPN, and first-identity checks; ticket-age and anti-replay policy are yours, and the engine default is off |
| Caller-driven readiness server | Proven | `tls_nonblocking.Server` has byte-stream and OpenSSL tests on Linux. `http` runs `just conformance-run-tls-readiness` in `just ci`, and `h2spec` over TLS passes on ubuntu-26.04 and macos-26 (run 44221027341, `503515f`, against `tls` v0.4.4 at `3ba8fbd`). |
| Caller-driven readiness client | Proven | `tls_nonblocking.Client` has in-memory handshake, ALPN, partial-write, and close_notify tests against `tls_nonblocking.Server`. `SocketClient` retains its loopback coverage. OpenSSL `s_server` tests run in the integration gate. Seven-byte reads and three-byte writes fragment the handshake and application data. The exchange verifies the generated certificate and hostname, negotiates `h2`, and transfers data in both directions. It also transfers data before and after a KeyUpdate. The request arrives while inbound plaintext remains partially consumed. OpenSSL's trace must contain the client's `update_not_requested` response. A disjoint ALPN test requires the exact OpenSSL `no_application_protocol` peer alert. Both directions send authenticated `close_notify`. `zig build footprint` reports the `Client` and `SocketClient` storage. HTTP's consumer evidence remains bound to its recorded dependency revision, not this commit. |
| kTLS | Proven | Linux only; key export and the kernel data plane |
| C ABI | Partial | Client lifecycle only; see `include/baskingspot_tls.h` |
| TLS 1.2 client | Partial, native backend | Narrow ECDHE/AEAD client in `src/tls12/`: extended master secret required, secure renegotiation signalled and post-handshake renegotiation refused, downgrade sentinel rejected, no static RSA suites. Rustls interop on two suites, a Docker-hosted TLS 1.2-only server, and policy tests pass. RFC 7905 §2 ChaCha20-Poly1305 record protection and pre-dispatch authentication of protected records repaired in this lane. TLSfuzzer client-mode conversations: 6 passed, 0 skipped, 0 failed; no BoGo run and no TLS 1.2 server; see below |
| DTLS, Windows | Out of scope | Not coming |

The default build selects `native` and links no libcrypto. `-Dcrypto=auto`
retains header detection. OpenSSL, AWS-LC, and BoringSSL are each CI-gated and
each passed the same conformance run. The default path completes native/native
and native/OpenSSL handshakes through the evidence in the table. Its facade
caller owns all primitive buffers. The C ABI stays libcrypto-only and rejects
`-Dcapi -Dcrypto=native`.

Native verifies RSA PKCS#1 v1.5 and RSA-PSS certificate-chain signatures and
RSA-PSS CertificateVerify with SHA-256/384/512, and loads unencrypted
P-256/P-384 PKCS#8 and SEC1 keys from PEM and DER, plus Ed25519 seeds from
PKCS#8. RSA signing and encrypted PEM remain unsupported (#215, #216).
RSASSA-PSS SubjectPublicKeyInfo issuer keys return
`CertificateSignatureAlgorithmUnsupported` because `rsa_pss_pss_*` is
unsupported (#219).

The engine itself, meaning parsing, framing, transcript, and record sequencing,
allocates nothing. The libcrypto backends allocate during setup and inside their
own routines, and that is stated rather than hidden.

Certificate signature verification and ECDSA signature arithmetic are not
part of that seam. CertificateVerify and certificate-chain signatures verify
in-tree:
ECDSA through `std.crypto`, RSA-PSS and RSA PKCS#1 v1.5 through the module in
`certificate_parser.zig`, and Ed25519 chain signatures through `std.crypto`.
ML-DSA chain signatures are the exception (#245): they call `crypto.mldsa.verify`,
which runs in the linked provider on OpenSSL, AWS-LC, and BoringSSL, and in
`std.crypto.sign.mldsa` on native.
ECDSA P-256/P-384 signing uses `crypto/ecdsa.zig` over `std.crypto` curve
arithmetic, with RFC 6979 nonces on every backend (#82, #183).
CertificateVerify accepts ECDSA P-256/P-384 and RSA-PSS only. Ed25519 is a
chain-signature scheme here. The libcrypto backend covers AEAD, SHA-2, key
exchange, ML-KEM, and RSA-PSS signing (#183). Native advertises RSA PKCS#1 v1.5 and RSA-PSS certificate-chain signatures and
RSA-PSS CertificateVerify, but no RSA signing.

## How a claim gets proven

A claim is proven when a command in this repository fails if the claim becomes
false. Four gates carry most of the weight.

**`just ci`** runs the unit tests, the handshake replays against OpenSSL, the
libcrypto and native backend lanes, the examples, the C ABI example,
auto-detected libcrypto conformance, and native conformance. It is the gate a change must pass before
it lands. **`just distribution-ci`** runs the distribution smoke as its own CI
job.

**TLS-Anvil** runs the full test catalogue against a wrapper around the engine,
as both client and server, on all three backends. The most recent all-backend
run, on a commit later than the qualified candidate, completed 437 cases per
role on each backend with zero unexpected results. The expected failures are the
DSA-root cases in #52, and the not-attempted rows are endpoint-mode cases the
harness did not exercise. The #91 series captures, with per-case results and
provenance, are committed under `docs/research/TLS_ANVIL_91_CHAIN_FIXTURE/`.

**tlsfuzzer** drives the server over a real socket with an independently
maintained TLS test suite. The conformance suite also connects the built client
to OpenSSL `s_server` and the built server to OpenSSL `s_client`. Client-side
behavior against a hostile server is covered by the unit and replay tests.

**The consumer gate** replaces the dependency pins in two downstream consumers
and runs their suites against one fixed tls commit. It proves the package works
outside this repository, which no amount of in-tree testing does. The procedure
is `docs/research/CONSUMER_GATE.md`.

Security claims rest on `docs/research/THREAT_MODEL.md` for the attacker model
and `docs/research/NEGATIVE_SPACE.md` for what the engine does with each class
of malformed input.

## Performance

No performance measurement compares native against libcrypto. The captures
below measure libcrypto builds.

Three n=10 captures, on an Intel `c7i.2xlarge`, a Graviton `c7g.2xlarge`, and
an Apple M1 Max. On every comparable application-data row, tls is faster than
OpenSSL libssl. Against rustls it wins every AES-GCM row and loses on small
ChaCha20 records, where rustls's ring path beats OpenSSL EVP.

The row-by-row accounting, including which rows are not comparable across
implementations and why, is in `docs/research/PERFORMANCE.md`. The raw captures
and the disassembly are next to it under `docs/research/perf/`. A 15% regression
gate compares a fresh n=10 capture against the committed baseline; it runs by
hand on EC2, not in CI.

The handshake row is deliberately excluded from cross-implementation claims.
tls verifies the server's CertificateVerify signature, rustls's harness uses a
verifier that does not, and libssl's behavior without a trust store is opaque.
The row is reported on its own.

## TLS 1.2 client (BPOZ-59)

The addition is `tls.tls12.Client`, a Sans-I/O client that reuses the
native backend's HMAC, PRF building blocks, X25519/P-256/P-384, AEAD and
certificate verifier. It offers ECDHE-ECDSA and ECDHE-RSA with AES-128-GCM,
AES-256-GCM and ChaCha20-Poly1305, plus the TLS 1.2 SCSV and an empty
`renegotiation_info` extension. It never offers a static RSA suite, and a
server that selects one is refused. The extended master secret is required,
not negotiated: a ServerHello without it fails with
`error.ExtendedMasterSecretRequired`. A ServerHello random ending in
`DOWNGRD\x01` or `DOWNGRD\x00` is rejected. After the handshake, a
plaintext HelloRequest or ServerHello receives `no_renegotiation` and
poisons the connection. The premaster, master, key block and ECDHE secrets
are wiped.

Commands run on this worktree (macOS arm64, Zig 0.17.1, OpenSSL 4.1.0):

| Check | Command | Result |
|---|---|---|
| Offline check | `./zig build check` | exit 0 |
| Lint | `./zig build lint` | exit 0 (no findings) |
| Unit tests, native | `./zig build test-unit -Dmodule=tls -Dcrypto=native` | exit 0; 375 passed, 0 failed, 12 skipped |
| Unit tests, default | `./zig build test-unit -Dmodule=tls` | exit 0; 1085 passed, 0 failed, 7 skipped |
| OpenSSL interop, previous | the two `s_server -tls1_2` tests | passed for ECDHE-ECDSA-AES128-GCM-SHA256 and ECDHE-ECDSA-AES256-GCM-SHA384 |
| Rustls interop | the two TLS 1.2 tests in `src/tls12/interop_test.zig` | macOS arm64: passed for the same two suites with Python 3.15.1 and Rustls 0.23.46 |
| Docker interop | Alpine container + `openssl s_server -tls1_2`, driven by `example-tls12_client` | exit 0; handshake, ALPN and HTTP response observed |
| BoGo client | not run | No Go toolchain (`go: command not found`) and no BoGo shim for this engine; pass 0, skipped all. `docs/research/BOGO_DEFERRED.md` re-open criteria are not met |
| TLSfuzzer client | 6 passed, 0 skipped, 0 failed | `../../../zig build tls12-client -Dcrypto=native` then `../../../.work/tmp/venv/bin/python -m pytest -v -rs tests/test_tlsfuzzer_client.py` in `libs/tls/conformance`; all six named conversations ran and passed against the pinned tlslite-ng/tlsfuzzer peer, including ChaCha20-Poly1305 and authenticated two-way closure; see below |

The TLSfuzzer client-mode harness is in `libs/tls/conformance/src/tlsfuzzer_client.py`
and drives `libs/tls/examples/tls12_conformance_client.zig` from the server side
through tlsfuzzer's `Runner`. Setup (pinned `tlsfuzzer` and `tlslite-ng` in a
lane `.work/tmp/venv`) is in `libs/tls/conformance/README.md`. The exact run on
macOS arm64, Zig 0.17.1, Python 3.15.1 was, from `libs/tls/conformance`:

```sh
../../../zig build tls12-client -Dcrypto=native
../../../.work/tmp/venv/bin/python -m pytest -v -rs tests/test_tlsfuzzer_client.py
```

It ended `6 passed` with `exit 0`. Passing conversations:
`TLS 1.2 ECDHE-ECDSA AES-128-GCM application data`,
`TLS 1.2 ECDHE-ECDSA AES-256-GCM SHA384 application data`,
`TLS 1.2 ECDHE-ECDSA ChaCha20-Poly1305 application data`,
`TLS 1.2 post-handshake HelloRequest refused`,
`TLS 1.2 downgrade sentinel rejected`, and
`TLS 1.2 missing extended master secret rejected`.

RFC 7905 §2 requires a 12-byte fixed IV XORed with the left-padded 64-bit
record sequence number and no explicit nonce. That is what the pinned
tlslite-ng peer implements; the former skip blamed the peer for following the
RFC and hid this client's four-byte-IV plus eight-byte-explicit-nonce layout.
The skip and its rationale are gone. Every application-data conversation now
ends with `closed=authenticated`: the client sends its own protected
`close_notify` and reports closure only after the peer's alert record verifies
under the read key and advances the read sequence. Stopping after application
data is no longer accepted as closure. The renegotiation conversation sends
an encrypted HelloRequest through tlsfuzzer's record layer and requires an
encrypted `no_renegotiation` alert. A deterministic regression in
`src/tls12/Client.zig` pins the exact ChaCha record bytes against an
independently computed nonce and tag, and pins AES-GCM's eight-byte explicit
nonce. Negative control: at the reviewed revision `4626b36e`, the same ChaCha
conversation fails in `ExpectFinished` with `TLSBadRecordMAC` from tlslite-ng.
BoGo remains pass 0 / skipped all: no Go toolchain is installed and the
deferral criteria in `docs/research/BOGO_DEFERRED.md` are not met.

The interop tests use `insecure_no_chain_anchor` for a generated self-signed
certificate. That is a test-only opt-in; a production caller supplies a trust
bundle and hostname. The TLS 1.2 row above is therefore not a production
readiness claim for arbitrary peers, and it is not covered by the qualified
candidate's TLS 1.3 conformance or consumer evidence.

## What is not proven

- **TLS 1.2 conformance evidence is partial.** Six tlsfuzzer client-mode
  conversations passed with no skips (see the table above); BoGo did not run
  at all. The only independent peer evidence beyond tlsfuzzer is OpenSSL
  `s_server`, locally and in Docker. There is no TLS 1.2 server
  implementation, no RSA-authenticated ECDHE interop row, and no client
  certificate support. Renegotiation is always refused; it is not implemented
  for either role. The accepted peer's chain is checked through the existing
  X.509 policy, but no TLS 1.2-specific certificate policy work was done.
- **Earlier independent TLS 1.2 findings were repaired in this lane.** After
  ChangeCipherSpec, alerts and handshake records are authenticated and
  decrypted before their content or payload is interpreted; the read sequence
  advances only after a verified tag. Protected `close_notify` is required in
  both directions before a conversation reports authenticated closure, and
  tampered alerts are rejected without dispatch. A protected HelloRequest or
  ServerHello gets an encrypted `no_renegotiation` alert, and the conformance
  conversation no longer sends a plaintext request. The TLS 1.2 PRF wipes its
  keyed state and per-block values, and the key schedule wipes its scratch
  buffers. Rejecting `DOWNGRD\x01` on a TLS 1.2 ServerHello is stricter than
  RFC 8446 §4.1.3 and can refuse TLS 1.3-capable servers that negotiate 1.2;
  that remains a documented choice.
- **No FIPS 140-3 claim, and the approved-only build cannot support one.**
  `-Dcrypto-approved-only=true` narrows negotiation to approved algorithms; it
  is an algorithm policy, not a validation. These operations run outside the
  linked module in every build: ECDSA signing and signature verification for
  certificate chains and CertificateVerify (#183), the TLS key schedule
  (`hmac.zig`, `hkdf.zig`),
  all randomness (`entropy.zig` fills ephemeral scalars and Hello randoms from
  the OS, so the module's DRBG is never used), and on OpenSSL the transcript
  hash (`SHA*_Init` bypasses the provider) and EC key construction
  (`EC_POINT_mul`, `EC_KEY_*`). A consumer that must use only validated
  cryptography should use a stack whose whole policy is inside the module. What
  the flag does buy is negotiation that an approved-mode peer accepts: AES-GCM
  suites, P-256/P-384 groups, and no X25519.

- **No external audit.** The security work here is an internal adversarial pass,
  not a third-party audit. Say so if you are evaluating it for a decision.
- **The qualified candidate predates the October 2026 audit.** PlanetScale's
  audit run `tls-95c3d57` found twelve issues in #153–#163. Each fix landed with
  a regression test after candidate `8814f1e`, but no gate run has re-qualified
  a commit that contains them. The candidate's qualification is evidence for
  that commit only.
- **Caller obligations.** Ticket storage, expiry, rotation, replay rejection,
  SNI partitioning, 0-RTT anti-replay, trust anchors, and the drive loop belong
  to you. The engine documents the seam; it does not enforce your policy.
- **The hardware matrix.** AMD, Graviton3, and Intel Macs are not measured. The
  claims cover the three captures named above.
- **The C ABI.** Client lifecycle only. Server shims, record-buffer access, and
  certificate verification do not exist in C yet.
- **Forced-HRR interop.** HelloRetryRequest is proven in memory and in
  TLS-Anvil. The harness does not yet force OpenSSL into HRR, so that path is
  not gated.
- **HTTP readiness client's dependency revision.** The caller-driven server
  clears its consumer gate: HTTP runs `just conformance-run-tls-readiness` in
  `just ci`, and `h2spec` over TLS passes on ubuntu-26.04 and macos-26 (run
  44221027341, `503515f`). The HTTP client transport still has loopback evidence
  only at the consumer layer. The OpenSSL peer evidence above belongs to this
  repository's `SocketClient` tests. Both HTTP results remain bound to `tls`
  v0.4.4 (`3ba8fbd`), HTTP's pinned revision, not this commit.
- **Deployment shapes beyond the tested profiles.** The resource and recovery
  checks cover the recorded Linux profiles, not every kernel, allocator, or
  connection pattern a deployment will see.

## Changing this page

A claim moves when its evidence moves, in the same commit. If you land work that
changes the status of a row, change the row. If you land evidence that a row is
wrong, fix it before you do anything else.

A stale readiness page is worse than no page: it is a claim nobody checked.

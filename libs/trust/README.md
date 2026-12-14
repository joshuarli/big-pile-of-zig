# trust

Trust roots, Laputa policy and admission for XSH's Linux and portable paths.
The library sits above `libs/tls`: it loads and validates root material and
applies policy, while the TLS verifier still owns path and hostname checks.
Supported targets are Linux (x86_64 and aarch64) and macOS arm64; the Linux
bundle list is compiled out elsewhere, and other targets are not supported.

## Contract

- Root bundles are strict PEM. Explanatory UTF-8 text is allowed between
  `CERTIFICATE` sections; unknown PEM markers, malformed base64, empty bundles
  and non-certificate DER are rejected. `bundle.parse` and the guard also
  require every root to parse as a CA certificate with a well-formed
  SubjectPublicKeyInfo.
- `bundle.check` is XSH's `net.validate_root_bundle`: it returns the first
  `Rejection`, whose `format` writes XSH's message, or null. It follows XSH's
  line rules, rustls-pemfile's section reader and rustls-pki-types' base64
  decoder, and accepts any certificate webpki 0.103 accepts as a trust anchor
  (`anchor.check`): v1 and non-CA certificates are accepted, and signatures
  and dates are not checked.
- Linux root selection uses `SSL_CERT_FILE`, then the first existing file in
  XSH's system-bundle list, then the sorted regular files of every
  `SSL_CERT_DIR` component. An empty directory component means the current
  directory. On portable paths only the explicit file and directories are
  used.
- `laputa-trust-policy-v1` is canonical: newline-terminated, positive
  non-padded generation, lowercase-hex `blocked-spki-sha256` lines, no
  duplicates or unknown fields. A missing policy means no blocks; a dangling
  policy symlink is an error.
- A verifier that loads its own PEM can supply `Options.verifier_pem`.
  The guard borrows those bytes for its lifetime, checks each file with
  `bundle.check` and requires their concatenation to match the loaded PEM.
  The verifier remains responsible for path validation and rejecting blocked
  anchors. The guard's own `roots` loader still requires CA certificates.
- The first observed policy and root bytes form a snapshot. Every admission
  re-reads the files and requires a byte-for-byte match; a change, removal or
  malformed replacement permanently invalidates the guard. Restoring the old
  bytes does not revive it.
- A blocked SPKI is rejected on the peer's leaf and intermediates and is
  filtered out of loaded roots. A policy refuses verification-disabled chains.
- `Guard.admit()` grants a capability after checking the snapshot. A transfer
  holding that capability finishes after a root change; the next admission
  fails with `error.RootsChanged`. A fresh guard created after the change
  admits normally.

```zig
var guard = try trust.Guard.init(alloc, io, .{
    .policy_file = "/etc/laputa/trust-policy",
    .roots = .{ .system = .{} },
    .environment = try trust.fromEnviron(alloc, environ),
});
defer guard.deinit();
const admission = try guard.admit();
try admission.checkChain(leaf_der, &intermediates, true);
// ... TLS verification with roots from guard.roots(alloc) ...
try admission.finishHandshake();
// ... transfer bytes ...
admission.complete();
```

## Known differences from XSH

- macOS `SecTrust` verification is provided by `trust.macos.verify` and
  `trust.secltrust`. It preserves XSH's ordering: admit, apply SPKI blocking to
  the certificates the peer sent, let the platform decide the chain, then
  recheck the policy and root snapshot. Native anchors the peer omitted are
  never inferred, so they are never subject to SPKI blocking. Verification
  jobs keep their inputs and completion alive after the caller abandons them;
  the caller owns the deadline and the validation time. Cloak's extra portable
  checks (pins, transparency, receipt expiry, required policies) are not part
  of this path. A configured CA file selects XSH's portable root-store path:
  `macos.verify` returns `ConfiguredRootsUsePortablePath` and
  `macos.portableRoots` supplies the filtered roots to the TLS verifier. On a
  non-macOS host `macos.verify` and `secltrust.evaluate` return
  `SystemTrustUnavailable`; the portable path is explicit and never silently
  substituted for a platform decision.
- Zig 0.17 has no global environment accessor. The host passes
  `SSL_CERT_FILE` and `SSL_CERT_DIR` through `Options.environment` or
  `trust.fromEnviron`; XSH reads them itself.
- `bundle.parse` root acceptance checks the DER envelope, CA bit and SPKI
  framing with `libs/tls`. XSH's `webpki` additionally applies its full anchor
  constraints and does not require the CA bit; `bundle.check` follows XSH.
  Path, validity and hostname verification remain the caller's TLS
  verifier's responsibility.
- `bundle.check` does not reproduce rustls-pki-types' 256 MiB limit on one
  PEM section's base64 text.
- SPKI blocking applies to the certificates a peer presents and to configured
  root files. As in XSH's portable path, native anchors a macOS peer omitted
  are never inferred or blocked here.
- The guard holds no transport. Admission bounds and deadlines belong to the
  network runtime (BPOZ-64), not this library.
- `macos.verify` keeps SecTrust evaluation on even when the caller reports
  `verification_enabled = false` and no policy is installed. XSH's disabled
  verifier skips chain validation in that configuration; this library does
  not, so a caller that needs XSH's development-mode behavior must use the
  portable path explicitly.

## Evidence

`tests/xsh-contract/trust` holds three cases ported from XSH `88c37ad` and
recorded by `scripts/xsh-oracle.sh`: two from
`tests/xsh/stdlib/net_trust.xsh` and one covering explanatory text and PEM
markers from `crates/xsh-net/src/trust.rs`. `./zig build test-unit
-Dmodule=trust` replays them and runs deterministic tests for SPKI blocking,
root selection, malformed material, the root-change admission rule, macOS
SecTrust scoped anchors and name policy, and abandoned-job reaping. The SPKI
digest used by those tests was checked against OpenSSL for the fixture root.
`./zig build --build-file libs/trust/build.zig test-sanitizer` reruns the
macOS and job tests with ThreadSanitizer.

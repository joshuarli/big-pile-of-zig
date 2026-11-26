# trust

Trust roots, Laputa policy and admission for XSH's Linux and portable paths.
The library sits above `libs/tls`: it loads and validates root material and
applies policy, while the TLS verifier still owns path and hostname checks.
Supported targets are Linux (x86_64 and aarch64) and macOS arm64; the Linux
bundle list is compiled out elsewhere, and other targets are not supported.

## Contract

- Root bundles are strict PEM. Explanatory UTF-8 text is allowed between
  `CERTIFICATE` sections; unknown PEM markers, malformed base64, empty bundles
  and non-certificate DER are rejected. Every root must parse as a CA
  certificate and have a well-formed SubjectPublicKeyInfo.
- Linux root selection uses `SSL_CERT_FILE`, then the first existing file in
  XSH's system-bundle list, then the sorted regular files of every
  `SSL_CERT_DIR` component. An empty directory component means the current
  directory. On portable paths only the explicit file and directories are
  used.
- `laputa-trust-policy-v1` is canonical: newline-terminated, positive
  non-padded generation, lowercase-hex `blocked-spki-sha256` lines, no
  duplicates or unknown fields. A missing policy means no blocks; a dangling
  policy symlink is an error.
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

- macOS `SecTrust` verification is BPOZ-61 and is not implemented here. This
  package covers the Linux and portable selection/verification paths.
- Zig 0.17 has no global environment accessor. The host passes
  `SSL_CERT_FILE` and `SSL_CERT_DIR` through `Options.environment` or
  `trust.fromEnviron`; XSH reads them itself.
- Root acceptance checks the DER envelope, CA bit and SPKI framing with
  `libs/tls`. XSH's `webpki` additionally applies its full anchor constraints;
  path, validity and hostname verification remain the caller's TLS verifier's
  responsibility.
- SPKI blocking applies to the certificates a peer presents and to configured
  root files. As in XSH's portable path, native anchors a macOS peer omitted
  are never inferred or blocked here.
- The guard holds no transport. Admission bounds and deadlines belong to the
  network runtime (BPOZ-64), not this library.

## Evidence

`tests/xsh-contract/trust` holds two cases ported from
`tests/xsh/stdlib/net_trust.xsh` at XSH `88c37ad` and recorded by
`scripts/xsh-oracle.sh`. `./zig build test-unit -Dmodule=trust` replays them
and runs deterministic tests for SPKI blocking, root selection, malformed
material and the root-change admission rule. The SPKI digest used by those
tests was checked against OpenSSL for the fixture root.

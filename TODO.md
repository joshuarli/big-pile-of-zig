# Open work

- Run the native gates on Linux x86_64 and Linux aarch64. Only macOS arm64 was
  available here; those archives are pinned and sha256-verified but their native
  execution is unverified.
- Vendor a pinned production TLS backend (OpenSSL or AWS-LC) and its build inputs.
  TLS tests currently use the host's OpenSSL via pkg-config; native crypto is a
  development backend.
- Run real `minisign` verification of toolchain signatures. The public key and
  detached signatures are committed; the `minisign` tool was not installed, so the
  launcher's optional signature check was not exercised.
- Exercise the archive-based consumer route with URL + hash once a public artifact
  host exists. The vendored path-dependency route is verified.
- Prove cross-branch module/type identity from external archive artifacts in the
  shared-dependency diamond. The vendored diamond compiles with one `stdx` copy.
- Finish the curated lint-rule backlog for imported sources, then tighten the gate
  in `docs/lint.md`.
- Restore the auxiliary downstream benchmark/conformance build roots that still
  declare remote competitor or oracle inputs (`libs/*/bench`, `libs/tls/integrations`,
  docs/slop results) as named prerequisite-gated lanes if those workflows are wanted.
- `baskingspot/bs` stays out of scope; no experimental compiler lane is planned.

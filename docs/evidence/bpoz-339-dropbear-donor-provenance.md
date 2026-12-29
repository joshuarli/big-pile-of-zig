# BPOZ-339 pinned Dropbear provenance and current donor status

The fixture Dockerfile pins Dropbear 2026.91-r0 from the fleet's signed
Alpine v3.24 mirror and base OCI digest
`2d75a80170d9754876d0afe00242df944d95f78d69098c39b1651fcb5aa789c4`.
Stuff `3afae110570efd5f10312b10a7e75a57c9b32726`,
`mirror/alpine.toml`, locks the exact AMD64 package SHA-256
`cba11fe37aa85d7259ae44d494544e869bb58879e35124d0ba33b32c3b1201d7`
and ARM64 `83547e6936b7c90b1625514bd3497d5c7152fcdb66bcae3b68a8e51fdfe31090`.
The AMD64 mirror APK was actually downloaded as 243731 bytes and the
full hash matched. Its .PKGINFO (read only, no installation or execution):

```text
pkgname = dropbear
pkgver = 2026.91-r0
builddate = 1779216580
arch = x86_64
origin = dropbear
commit = e56a1d711fb2dd69206223dcdfd609d91d40ad02
```

That exact commit identifies
[Alpine aports 2026.91 upgrade](https://github.com/alpinelinux/aports/commit/e56a1d711fb2dd69206223dcdfd609d91d40ad02).
Its actual APKBUILD uses upstream 2026.91 source and stock options;
no explicit signal privilege disable. Stuff mirror locks the stock
package's digest, not a separately owned Dropbear source fork. Relevant
Stuff/buildlib/usr/organization code search did not identify an owned
Dropbear patch; absence from the code search is not an exhaustive
ownership assertion.

Directly inspected upstream 2026.94, 2026.95, and exact current main
`30af07774f6addd195f87db13e1a009e9973d3a6` source, including
`src/dbutil.c`, `src/svr-main.c`, and `src/svr-chansession.c`.
All retain the relevant fork/child signal setup, server TERM handler
and direct child kill path; no apparent repair by source inspection.
A newer tag alone is not a justified fix. No provider, package pin,
image, or upstream repository was changed and no external submission
was made. The actual ready witness and retained original skip evidence
are in `bpoz-337-dropbear-second-proof.md`; subsequent deterministic
pre-exec signal delivery and donor correction need a distinct approved
native proof.

## Integration boundary

This branch overlays the exact previously proven fixture changes onto
post-#218 main `0c0ffc27324aa0c93fc170335646b64cdd4d8862`. The original
staged TODO number 338 was never published and is now superseded by
BPOZ-339 (Next340), because main assigned BPOZ-338 to reference promotion. The actual hosted v2 proof source was
5e7192ae before #218 integration; its fixture code blobs are identical,
but a fresh combined-tree verification is a coordinator decision.
BPOZ337's original canonical ticket is retained for that decision.
No mirrored ticket was created by this branch.

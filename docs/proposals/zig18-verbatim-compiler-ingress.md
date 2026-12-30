# Proposal only: immutable Zig development compiler input ingress

**HOLD** — no publication, repository edit outside this proposal, upload,
release, new credentials, or retry is authorized by this document.

Exact source input: official Zig development 0.18.0-dev.2026+93ba569b8 for
Linux x86_64, 57622228 bytes, SHA-256 `261029d23b9fcfa9d8f5f6addac84b3527e76c539f2e5529ad001d42b0f027ab`.
The discovery source remains `2383eb07c55aec5ca6147e9af610e09a091b951f`;
the 56-ID acceptance denominator and prior package evidence are unchanged.
Two hosted attempts halted before OCI execution on the same official archive:
90s received 56,049,409 bytes; 180s received 28,802,817 bytes. Neither attempt
admitted input SHA or executed discovery. No broader transport widening.

No verified exact cached archive was found:
- live fleet static mirror catalog generation
  `cced93bee2109b378b5b72b18f34bc28506fca319467b1380db90d4eff9a6f53`
  (1,021 artifacts) and current manifest do not list the exact SHA/version;
- documented direct OCI origin returned 404/no-store for that digest;
- all ten inspected earlier Zig18 run artifacts were too small to contain the
  exact 57,622,228-byte compressed archive. No unverified alternate mirror.

## Minimal proposed manifest entry (not applied)

Stuff's existing `mymirror` documents `verbatim = true` as preserving
upstream bytes and publishing exactly the supplied path-safe ID without repacking.
A content-addressed ID is valid under its slug rules (no plus sign in the ID).
The manifest does not document a size field; the consumer lock enforces size.

```toml
[[artifact]]
id = "sha256-261029d23b9fcfa9d8f5f6addac84b3527e76c539f2e5529ad001d42b0f027ab.tar.xz"
version = "0.18.0-dev.2026+93ba569b8"
url = "https://ziglang.org/builds/zig-x86_64-linux-0.18.0-dev.2026+93ba569b8.tar.xz"
sha256 = "261029d23b9fcfa9d8f5f6addac84b3527e76c539f2e5529ad001d42b0f027ab"
verbatim = true
```

This is a **proposed** entry in the user's existing `stuff/mirror/manifest.toml`;
it is not present or published. No strip/keep transformations. No new registry
or service. Existing mirror publication authority is required to make this
entry live, using the normal reviewed `stuff publish mirror` workflow.
Do not add a mutable or unpinned URL to a consumer.

## Proposed consumer input lock row (only after verified publication)

```json
{
  "name": "zig-0.18-dev-amd64-official",
  "version": "0.18.0-dev.2026+93ba569b8",
  "sha256": "261029d23b9fcfa9d8f5f6addac84b3527e76c539f2e5529ad001d42b0f027ab",
  "size": 57622228,
  "urls": [
    "https://mirror.17166969.xyz/current/sha256-261029d23b9fcfa9d8f5f6addac84b3527e76c539f2e5529ad001d42b0f027ab.tar.xz",
    "https://ziglang.org/builds/zig-x86_64-linux-0.18.0-dev.2026+93ba569b8.tar.xz"
  ]
}
```

Buildlib `locks.load_sources` accepts this row in the `inputs` list of a
schema_version 1 source lock; `fetch_input` checks exact size and SHA-256,
returns an existing verified local file untouched, tries explicit URLs in
order, and publishes only verified bytes atomically. Its automatic mirror
fallback is APK-only and is not applicable here. The digest-named static
mirror URL is proposed, not a verified serving location yet.

Owner/fleet mirror publisher must explicitly authorize the new manifest
entry and normal publication; verify the live immutable generation catalog,
published exact size and SHA-256, and unchanged original archive bytes before
any consumer lock or proof is updated. Another later review authorizes an
exact discovery proof from those admitted inputs. Do not alter source,
production Zig pin, package qualification or execution limits. If existing
publication authority is unavailable, retain the external-acquisition HOLD.

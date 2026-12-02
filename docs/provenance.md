# Provenance — Baskingspot ecosystem consolidation

The initial consolidation was recorded on 2026-11-24. The inventory and totals
below describe that snapshot. The machine-readable record is `provenance.json`.

Evidence: `.repos-inventory.tsv` (36 repositories), shallow upstream clones with full `.git` history at `.work/imports/<name>`, dependency map at `.work/tmp/depmap.json`, and the imported destinations under `libs/`, `tools/`, `support/`, `vendor/`. Commit SHAs are `git -C .work/imports/<name> rev-parse HEAD`; source URLs are the observed `origin` remotes (`git@github.com:baskingspot/<name>.git`, including `.github`). Baselines come from the original `build.zig.zon` in each clone and were cross-checked against `depmap.json`. License identifiers are inferred from file titles/text; no file carries an explicit SPDX header.

## Totals

- 36 inventory repositories: **35 imported**, **1 excluded** (`bs`).
- 27 original `build.zig.zon` files: `0.17.1` ×1 (`grpc`), `0.17.0` ×20, `0.16.0` ×6. Baseline **not recorded** for 9 repositories (`bs` plus the 8 non-Zig support repos).
- 45 dependency edges: 16 production, 25 test, 4 lazy; 2 are third-party (`zio`, `ucd`).
- 27 root `build.zig` files, 30 nested `build.zig` files; 22 exact `if (b.pkg_hash.len != 0) return;` guards, plus 2 variant guards (`tools/docgen/build.zig` uses `const is_root = b.pkg_hash.len == 0`; `libs/uring/build.zig` uses `if (b.pkg_hash.len == 0)`).
- 34 brand-asset directories holding 174 files; 32 of those directories include a proprietary brand `LICENSE`.

## Commits, destinations, baselines

| Repository | Destination | Commit SHA | `minimum_zig_version` |
| --- | --- | --- | --- |
| .github | support/org | 3f65ca476d710f3ceeaf5e4bf46020c94cf85194 | not recorded |
| aho-corasick | libs/aho-corasick | 55ea8818f9d0e186e35ee08ac7ba1854aca8f6dc | 0.17.0 |
| bencode | libs/bencode | 77d898c56dda70ec6899e57174a838e686b0b830 | 0.17.0 |
| bs | excluded: out of scope | not recorded (no clone) | not recorded |
| cli | libs/cli | a8075bc26e12a4d60adff9523733fe234751dc8e | 0.17.0 |
| compress | libs/compress | 3f466adc8e537c90c98d411f8288aa0c423810b4 | 0.17.0 |
| docgen | tools/docgen | f899f61d1791e3684a4e24477b24435fae6e24e4 | 0.17.0 |
| encoding | libs/encoding | 2f5c4231a59eacc53573c45d3eb288ed3fc29163 | 0.16.0 |
| fastmem | libs/fastmem | 7a722f67bff0af8be0dfc2294da3ab6283adadf8 | 0.17.0 |
| gh-actions | support/gh-actions | c62465aafc43dc3fdded9cb251680e857a30b51b | not recorded |
| grpc | libs/grpc | b50431779674b2d1270cb798c50ba12689591e4e | 0.17.1 |
| homebrew-tap | support/homebrew-tap | 5f8471427abc6603c81bd600be84df51b807fb2e | not recorded |
| html | libs/html | 95e5988b069e708c89386c9b9b76649ed09a316e | 0.16.0 |
| http | libs/http | c2e70319cc6e77f53bfffa438cfef4ba6f3d99bc | 0.17.0 |
| image | libs/image | e764ff8a71471c0e1ad53aaf2f288bbd030244d1 | 0.16.0 |
| infra | support/infra | 53f1034d41ee996b61493782bc7cd743af0e4f11 | not recorded |
| json5 | libs/json5 | afd6c6a791948129052cf111e79e2232b43d9210 | 0.17.0 |
| metrics | libs/metrics | e60c3359438933dca64578a5e8565601d626232b | 0.17.0 |
| nix | support/nix | db08011a614eed3f04c6f22e613048aed607f792 | not recorded |
| pg | libs/pg | 6c0aa97e05a39a14e7ad049eb495af4f1137b913 | 0.17.0 |
| protobuf | libs/protobuf | 4a08bc93c27a3c43bb8bdd617b62e3c0a7afe2f0 | 0.17.0 |
| quic | libs/quic | 0aeedbe4691c89df84d0df4f880ff0a5f62de572 | 0.17.0 |
| site | support/site | c11a00ba59df7398e4ec2f982f5d64e08cfcf39b | not recorded |
| skills | support/skills | 160d7d26c7ae7b9585e86900c2311d42d9634b18 | not recorded |
| stdx | libs/stdx | 567cfbe9ad95f5b3f10d4eddd655ef93d5eb3bc3 | 0.17.0 |
| testingx | libs/testingx | 572fdeeab652857ba0af03ed2f50ce117a0c66d5 | 0.17.0 |
| text | libs/text | e6ac19bd3a74dc411d2263d794539bc6604bd331 | 0.17.0 |
| tls | libs/tls | 83f5630114cf624f12d26d3877720c7e4e02dda9 | 0.17.0 |
| toml | libs/toml | 12e5bd2d1aba91818c35ad2b9efd2b9c2c9e1ae3 | 0.17.0 |
| tracy | libs/tracy | 95d718fbaa8a250e58d7f401ae5da0790470893a | 0.17.0 |
| uring | libs/uring | 2511ddbeb2ad6d3bc9e51d84310ae09844623a8d | 0.17.0 |
| utf | libs/utf | 810b70233d9725929dfffd7b49a100384a652994 | 0.16.0 |
| websocket | libs/websocket | 215f2c670cc17e4485433287b6a550f618f3d365 | 0.17.0 |
| zig-docker | support/zig-docker | 614b168d0dd4b72dd7cac4500a8ab6dd34128744 | not recorded |
| zigdoc | tools/zigdoc | 1ed5cbf4b51b605952eea1026086354c49975d6c | 0.16.0 |
| ziglint | tools/ziglint | 4e6aa5f1a74151a4ecce8098f88bfa6b1cf40988 | 0.16.0 |

## Licenses

- 41 root-level license files across the 35 imported repos: MIT ×38, Apache-2.0 ×2 (`tls/LICENSE`, `stdx/LICENSE-APACHE`), Unicode-3.0 ×1 (`text/LICENSE-UNICODE`). `tls` is Apache-2.0 licensed; `stdx` also carries `LICENSE-ZIG` (MIT-expat text). Other extra license files: `json5/LICENSE-ZIG`, `tls/LICENSE-ZIG`, `tracy/LICENSE-ZIG`.
- Third-party notices (`THIRD_PARTY.md`) present in 11 repos: aho-corasick, compress, encoding, fastmem, html, image, json5, stdx, text, toml, tracy.
- Brand `LICENSE` files under `docs/static/` and `support/org/brand/assets/LICENSE` state that the marks are all rights reserved and that the repository MIT license does not cover them. They are not MIT files and carry no SPDX identifier.
- `bs`: license files not recorded (no clone).

## Dependency graph

Classification uses the original zon's `.lazy` flag plus observed `build.zig` use: production edges feed shipped modules/tools, test edges are lazy deps fetched behind the root-build guard for test/bench/conformance steps, and lazy edges serve optional examples or generation only.

- **Production (16):** bencode→stdx; compress→fastmem; docgen→cli, stdx; encoding→utf; grpc→http, compress, stdx; http→tls, quic, stdx; image→compress; pg→stdx; quic→tls; tls→stdx; zigdoc→ziglint.
- **Test (25):** `testingx` (lazy test runner/bench engine) in 22 repos — aho-corasick, bencode, cli, compress, docgen, encoding, grpc, html, http, image, json5, metrics, pg, protobuf, stdx, text, tls, toml, tracy, uring, utf, websocket; plus grpc→**zio** (evented arm of the integration bench), websocket→http (echo/Autobahn conformance example), protobuf→stdx (guide adapter test).
- **Lazy (4):** grpc→protobuf (example codec), grpc→tls (optional `-Dtls` module), http→cli (curl example), text→**ucd** (`regen`/conformance input).
- `zigdoc`→`ziglint` points at an upstream archive, `https://github.com/rockorager/ziglint/archive/refs/tags/v0.5.3.tar.gz`, rather than the imported baskingspot clone.

Pinned external inputs (both lazy, recorded as `third_party` in JSON):

| Input | Pin | Hash from original zon | Observed destination | Notes |
| --- | --- | --- | --- | --- |
| zio | `git+https://github.com/lalinsky/zio#5357759537d43c902d04c57cfa1a8a9e2a574fe3` | `zio-0.20.1-xHbVVEIyLwBDRNXDTm2cJE9-yMPIbVICCUcelHSMDgz6` | `vendor/zio` (v0.20.1, baseline 0.17.0, MIT permission text in `LICENSE`) | Declared by `grpc`, test-only evented integration arm. |
| UCD | `https://www.unicode.org/Public/18.0.0/ucd/UCD.zip` | `N-V-__8AANHxWwIt4EQAd6ed2GJB3LAy6HBNZO-fmag0ZqR4` | `vendor/ucd` (18.0.0, baseline 0.17.1); `UCD.zip` observed at `.work/tmp/ucd/UCD.zip` | Declared by `text` for regen/conformance; Unicode-3.0 title observed in `libs/text/LICENSE-UNICODE`, no LICENSE file in `vendor/ucd`. |

Imported `build.zig.zon` files use local `.path` dependencies (for example `libs/grpc/build.zig.zon` points at `../http` and `../../vendor/zio`); original URLs and hashes remain in the clones and in `depmap.json`.

## Nested build roots and test roots

- `aho-corasick`: `libs/aho-corasick/tools/build.zig`
- `compress`: `libs/compress/bench/build.zig` and three `libs/compress/docs/slop/results/*/build.zig` harnesses (`flate-encode-clears-20261103`, `flate-packed-entries-20261102`, `flate-short-streams-20261102`)
- `encoding`: `libs/encoding/bench/build.zig`, `libs/encoding/bench/comptime/build.zig`, `libs/encoding/bench/io/build.zig`
- `fastmem`: `libs/fastmem/src/export/two_packages/build.zig`
- `skills`: `support/skills/eval/scaffold/build.zig`
- `tls`: `libs/tls/conformance/build.zig`, `libs/tls/integrations/tls-ktls/build.zig`, `libs/tls/integrations/tls-nonblocking/build.zig`, `libs/tls/integrations/tls-std/build.zig`, `libs/tls/tests/distribution-consumer/build.zig`
- `utf`: `libs/utf/bench/build.zig` and 14 `libs/utf/docs/slop/results/*/build.zig` harnesses

Test/bench/conformance root directories are enumerated per repository in `provenance.json` (for example `libs/tls/conformance`, `libs/grpc/conformance`, `libs/testingx/tests`, `libs/text/bench`, plus non-Zig test directories under `support/infra`, `support/site`).

The exact `if (b.pkg_hash.len != 0) return;` guard appears in 21 library root builds and in `libs/tls/integrations/tls-nonblocking/build.zig`; `docgen` and `uring` use the variant guards noted above. No such guard was observed in `fastmem`, `testingx`, `zigdoc`, `ziglint`, or the support repos.

## Brand exclusions

- Canonical marks: `support/org/brand/assets/` (11 files: `logo.svg`, `logo-dark.svg`, `favicon.svg`, `social.svg`/`.png`, `avatar.svg`/`.png`, `avatar-round.svg`/`.png`, `badge.svg`, `mark-mono.svg`). `support/org/brand/README.md` documents the mark; `assets/LICENSE` reserves all rights.
- 33 further asset directories (mostly `docs/static/` in libraries, tools and support repos, plus `support/nix/docs/fixture/static` and `support/site/router/static`) hold 163 more mark files. 32 of the 34 directories include a `LICENSE` stating the marks are all rights reserved and not covered by the repository MIT license.
- Additional brand files: `support/nix/docs/theme/static/badge.svg`, `libs/tls/just/brand.just`, and generator code `support/org/brand/tools/brand.py` / `lettering.py` (generator code is MIT per the brand README and LICENSE).
- **Disposition:** all 174 brand/mark image files (including the chart SVGs) were deleted from the imported tree and are excluded by `.gitignore`; `support/org/brand/` was removed. Factual upstream attribution remains in text and in this manifest. Codec corpus images under `libs/image/corpus/` are test data, not branding, and remain.

## Support repos (retained separately, not applied as infrastructure)

`.github` → org profile/templates/docs/brand retained under `support/org`; `gh-actions` → shared workflows and pinning scripts; `homebrew-tap` → Homebrew casks; `infra` → OpenTofu fleet modules/stacks; `nix` → flake-parts dev-shell modules; `site` → router, Zig mirror, Worker/Terraform material; `skills` → agent skill instructions and scaffold; `zig-docker` → Docker image build files. All are recorded as packaging/CI/docs/skills material only; none was installed, applied, deployed or executed as part of this consolidation.

## Explicit `bs` exclusion

`bs` appears in `.repos-inventory.tsv` but has **no clone** at `.work/imports/bs`. It is recorded as `"status": "excluded"`, destination `"excluded: out of scope"`, and was not imported. Its commit SHA, source URL, license files, compiler baseline and dependency edges are **not recorded**. `support/homebrew-tap/Casks/bs.rb` is retained as packaging material from the homebrew-tap repo; it is not an import of `bs`.

## Gaps

- `bs`: no upstream clone, so SHA and all other upstream facts are not recorded.
- Nine repos have no `build.zig.zon`; their compiler baseline is "not recorded".
- No license file contains an explicit `SPDX-License-Identifier` header; SPDX IDs above come from license titles/text only.
- `vendor/ucd` has no LICENSE file in the tree; Unicode-3.0 is observed only in `libs/text/LICENSE-UNICODE`.

## Upstream tracking

The Baskingspot libraries are the foundation of this tree, so they are tracked
upstream closely. The commit table above is the base for each one. Two practices
follow from it.

Each Baskingspot library is periodically compared with its upstream default
branch. An upstream change worth having is taken as its own commit that names
the upstream commit. The library's row and `provenance.json` entry then move to
that commit. A local change that diverges from upstream on purpose is recorded
in the library's own documentation.

When work here improves a Baskingspot library in a way that is worth upstream's
review, it is prepared as a focused upstream draft. Examples are a real defect fix
with its reproduction, or a capability such as a TLS 1.2 client. Style, lint and
mechanical churn never qualify. A draft lives on a branch of a `laputa-systems`
fork of the upstream repository. It is one self-contained change on the upstream
base, carries its own tests, and its description follows the `bug-report` skill.
Opening the pull request on `github.com/baskingspot` needs the owner's explicit
approval for that pull request.

Donor code imported for the XSH campaign (`docs/roadmap.md`) is different. It is
a snapshot that becomes code maintained here and is modified freely. An upstream
draft for a donor is prepared only when the fix is clearly valuable upstream.

### December 2026 resync

The 2026-12-02 inventory had 38 repositories. Eight imports were unchanged,
27 had moved, two were new, and `bs` remained excluded.

- Adopted [SigV4](https://github.com/baskingspot/sigv4/tree/1d462dd46261836aad1c308de01cabbeac7906df)
  in `libs/sigv4` for AWS request signing and presigning. Production needs only
  Zig's standard library. The tests use local `testingx) and keep the AWS
  corpus, Apache-2.0 license, and NOTICE.
- Backported raw LZ4 and shared Snappy match copying from `compress`, UTF-8
  validation and CRC32C from `stdx`, the TOML and WebSocket UTF-8 changes,
  pointer-based histogram folds from `metrics`, the QUIC loss-timer test
  correction, and the quieter `zigdoc` CLI. The `resync` record in
  `provenance.json` pins the source commits. The original import bases remain
  the comparison anchors.
- Kept the existing histogram `Bounds` API and the local TLS 1.2 implementation.
  The LZ4 format note links to the pinned specification. The external LZ4
  oracle drivers were outside the backport.
- Deferred the upstream TLS, HTTP/3, and QUIC changes that cross protocol and
  provider boundaries. The new `crypto` package belongs with the TLS migration.
  The remaining Ziglint resolver and rule changes need reconciliation with the
  local module graph and lint profile. The io_uring changes need Linux coverage
  and review of their public tick fields.
- Skipped upstream CI, release and deployment changes, branding, and Nix lock
  churn. The checkout continues to use its pinned compiler and local packages.

## Campaign donor imports

Donors are recorded in the `donors` array of `provenance.json`. Each entry has
`name`, `url`, `commit`, `license`, `notices`, `destination`, `included_paths`,
`excluded_paths` and `fixture_budget`. `license` names the upstream license file,
its SPDX identifier and the SHA-256 of the pinned file, so the import can verify
the exact bytes it copied. `notices` lists further upstream notice files that
must exist at the pinned commit. `included_paths` are copied verbatim;
`excluded_paths` are documented and must not overlap them. `fixture_budget`
records the byte cap and the included paths counted against it; the default cap
is 5 MiB per donor, and a larger cap must name the ticket that permits it.

The import procedure is:

1. Add the donor entry to `provenance.json` with every field above.
2. Run `python3 ./scripts/import-donor.py <name>`. The script fetches the pinned
   commit into `.work/imports/<repo>`, checks out that commit, verifies the
   license hash, notices and fixture budget, then replaces the destination with
   only the included paths. Re-running it is idempotent: it restores the clone
   to the pinned commit and writes the same bytes. It refuses to overwrite
   unmanaged files already in the destination, so port work cannot be silently
   clobbered.
3. Verify the imported tree, then commit it as
   `chore(import): snapshot <donor> at <short-sha>`.
4. Run the donor's own tests, then port and register the library in later
   commits as described in `docs/roadmap.md`.

The import writes a `.donor` marker at the destination root holding one line,
`<name> <commit>`. `scripts/check.sh` uses it to catch a donor tree with no
provenance entry, and checks each declared donor for its destination, marker,
license file and every included path. Removing a license or deleting a donor
entry therefore fails `./zig build check`.

`deatil/zig-sm3` is the worked example: pinned at
`2d7ae4cfcc608eeac99436d3605e07af12495533`, it keeps `LICENSE`, `README.md` and
`src/sm3.zig` under `libs/digest`, excludes the upstream build files and CI
configuration, and carries no fixtures.

```
python3 ./scripts/import-donor.py deatil/zig-sm3
./zig build check
```

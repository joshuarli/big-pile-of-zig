# Provenance — Baskingspot ecosystem consolidation

The initial consolidation was recorded on 2026-11-24. The totals describe
that snapshot. The commit table tracks reviewed upstream bases through the
resyncs. The machine-readable record is `provenance.json`.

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
| .github | support/org | f9c623dcba5f3d209c980697ab307cfe4e59f2d2 | not recorded |
| aho-corasick | libs/aho-corasick | 6ce6555115db9144eada2997ffec672b3228819a | 0.17.0 |
| bencode | libs/bencode | 25e2510b8ab00ba63905a3eee6eaee7c2f62ca39 | 0.17.0 |
| bs | excluded: out of scope | not recorded (no clone) | not recorded |
| cli | libs/cli | 4cf7ba9be70cb2c97b7fcea1410a74977dda1126 | 0.17.0 |
| compress | libs/compress | 9b58e4b3b36128f6151e088f7edcd4073f45df16 | 0.17.0 |
| crypto | libs/crypto | 94a41333b13ce78bcc49638842ad987bdacf2ae9 | 0.17.0 |
| docgen | tools/docgen | f899f61d1791e3684a4e24477b24435fae6e24e4 | 0.17.0 |
| encoding | libs/encoding | 2f5c4231a59eacc53573c45d3eb288ed3fc29163 | 0.16.0 |
| fastmem | libs/fastmem | 98fe5f8ea102f5f055a5c3c6715281f3d6727861 | 0.17.0 |
| gh-actions | support/gh-actions | 63ffee4b734d76cba360f97ab71f134f680fe99d | not recorded |
| grpc | libs/grpc | bd2617e407cd2a40a3eac97e8c9f9ba49e722d93 | 0.17.1 |
| homebrew-tap | support/homebrew-tap | cec3abb17fa7a63f88c0c3ff2ebc9b08eb7c21a2 | not recorded |
| html | libs/html | 95e5988b069e708c89386c9b9b76649ed09a316e | 0.16.0 |
| http | libs/http | 1ad7acbaf9d37f335b72b961b509a314344e2f5e | 0.17.0 |
| image | libs/image | 3975cd428ff6e2637d2e2bbea6bdf0ad78f57e25 | 0.16.0 |
| infra | support/infra | c941269566dc634534fc935a5988e268e0d7f086 | not recorded |
| json5 | libs/json5 | b358c09f97663a453aaa438a0bf63f9e223e7db6 | 0.17.0 |
| metrics | libs/metrics | 0d23594fae1f7dff651d75b844814ecf4466ec62 | 0.17.0 |
| nix | support/nix | db08011a614eed3f04c6f22e613048aed607f792 | not recorded |
| pg | libs/pg | 8ed4c286bdc0a08928d0a892137ae00ee7f93330 | 0.17.0 |
| protobuf | libs/protobuf | 79d23cf7796baddce9f401c4640a99c1c4fe1325 | 0.17.0 |
| quic | libs/quic | 1657d6e1052162cbbec046b562fbab63ea81bd7d | 0.17.0 |
| site | support/site | c11a00ba59df7398e4ec2f982f5d64e08cfcf39b | not recorded |
| skills | support/skills | a0e88efd263fba3be2d35ed90fdf97b160d78c98 | not recorded |
| stdx | libs/stdx | 1e0886d26e542bfa6f5ceb0493abe42851b8291c | 0.17.0 |
| testingx | libs/testingx | 48c39775cf69dbc04ff4bbcfef763fba1f1846a2 | 0.17.0 |
| text | libs/text | 801d11be070668577aa582ebbcc041114050d2cf | 0.17.0 |
| tls | libs/tls | c26558c28d0c9783430e270e1166f63175190898 | 0.17.0 |
| toml | libs/toml | 133dbbedb5d9016a3359cd52d916947114876a1e | 0.17.0 |
| tracy | libs/tracy | a53431b5c484ddaab2da8fdd30f52754cfe1cb0d | 0.17.0 |
| uring | libs/uring | ff3222f4e29b23940f6899bfc1117ba5a2c9bba2 | 0.17.0 |
| utf | libs/utf | 9650a3c2c8a658df0628a95f1ed76e938ba003f0 | 0.16.0 |
| websocket | libs/websocket | 8973b87a7a8d7b14459d478a7cadce5369b97a4f | 0.17.0 |
| zig-docker | support/zig-docker | 4bfc36206e03998360a958121b12411ce4e44850 | not recorded |
| zigdoc | tools/zigdoc | 115df043f92b7a7263a5de7f1bc29e445298ee9f | 0.16.0 |
| ziglint | tools/ziglint | d24901cf438641773e60496ad50210e4fc729252 | 0.17.0 |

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

### December 2026 resync, second pass

The 2026-12-11 inventory had 38 repositories: three unchanged (`docgen`,
`html`, `encoding`), `crypto` untracked, `bs` excluded, and the rest
moved. The commit table above now shows the advanced bases. The `resync` record
in `provenance.json` lists each `from` and `to` pair, the backports, and the
deferrals.

- Advanced to the upstream head after reviewing the whole range: `aho-corasick`,
  `bencode`, `cli`, `compress` (raw LZ4 oracle drivers and tests), `fastmem`,
  `grpc`, `json5`, `metrics` (v0.6.0), `pg`, `protobuf` (v0.3.0), `sigv4`,
  `stdx` (v0.8.0), `testingx`, `text`, `toml`, `uring`, `websocket`, and
  `zigdoc` (build configuration reader for 0.17 and its tests). `utf`, `image`,
  `tracy`, `infra` and `homebrew-tap` moved only in CI and lock files, so their
  bases advanced with no source change. The Python and shell tooling in
  `.github`, `gh-actions`, `skills` and `zig-docker` advanced with them.
- The `metrics` histogram `Bounds` type is now `limits`, as upstream renamed
  it in v0.6.0. No other module in this checkout used `Bounds`. The `uring`
  `Tick.entered` and `Tick.waited` fields became methods over `Tick.enter`; no
  other module reads them. The `uring` tests need Linux io_uring, so on this
  host they were compiled for `x86_64-linux` but not run.
- Backported ML-DSA certificate chain verification (`tls` 3874f63, #245) and the
  `crypto` `mldsa.verify` seam (b718b53) into the in-tree provider in
  `libs/tls`. The native backend verifies with `std.crypto.sign.mldsa`; OpenSSL,
  AWS-LC and BoringSSL use the libcrypto raw-key verify. ML-DSA-44, -65 and -87
  join `signature_algorithms_cert`, so the ClientHello grows by six bytes and the
  handshake wire goldens were regenerated. The `tls` base stays at 83f5630.
  `tests/fixtures/openssl_replay.txtar` was not re-recorded, so the bench
  replay of a captured OpenSSL flight needs a new capture before it runs again.
- Deferred, with the base kept: `tls` (the rest of the range), `quic` and
  `http` (both need the tls 0.6 handshake API), `ziglint` (new rules and
  dependencies), `nix` (an untestable toolchain package set) and `site`
  (deployment and styling). The `crypto` package stays unadopted until `tls`
  migrates to it.
- Skipped upstream flake locks, workflows, deployment configuration and brand
  assets, and kept `bs` excluded.

### December 2026 resync, deferred packages

- Reviewed the 113-commit TLS range from `83f5630` to `c26558c`. The head is
  v0.8.0 and includes the 0.6 handshake API, later key-share controls, and the
  ML-DSA backports. Consumers use the new credential, handshake scratch, and
  state APIs. The monorepo retains native as its production backend, the local
  TLS 1.2 client, and the Rustls loopback tests.
- The TLS provider matrix passed on macOS arm64. Native passed 1,123 tests with
  16 skipped. Auto with OpenSSL 4.1.1 passed 1,202 with 9 skipped, and the
  approved-only policy passed 1,127 with 84 skipped. Root `check`, `lint`,
  `export`, `export-check` and the fresh and relocated M0 gate passed.
- Imported `crypto` at `94a4133` under `libs/crypto`. It supplies TLS with its
  native and libcrypto provider seam. It has no production Zig dependencies.
  The import includes the MIT license and third-party notices for the
  ARM64 implementations and test vectors. This revision supports native
  ML-KEM-1024 and takes KEM handles by pointer. `../../zig build test -Dcrypto=native`
  from `libs/crypto` passed on macOS arm64 (65 passed, 11 skipped) and in the
  pinned arm64 Alpine image below (72 passed, 4 skipped).
- Reviewed all 25 QUIC commits from `0aeedbe` to `1657d6e` and all 41 HTTP
  commits from `c2e7031` to `1ad7aca`. QUIC uses the TLS handshake core
  and adds `stdx` for its connection table. HTTP gains the HTTP/3 client,
  QPACK encoder and streaming changes. The local HTTP/1.1 and HTTP/2 pool
  and the optional HTTP/3 dependency remain in place.
- Reviewed all 21 Ziglint commits from `4e6aa5f` to `d24901c`. The tool
  uses local `cli`, `stdx` and `testingx` and retains scoped named imports
  from the local build graph. The root lint profile keeps its existing rule
  list. Z037 remains opt-in because it flags unused declarations in imported
  TLS code and tests, including `max_leaf_pub_key` and the differential test
  backend. Z038 remains opt-in because existing HTTP and TLS constructors
  use qualified calls such as `Encoder.init(...)`, and the rule requires
  explicit type annotations with anonymous method calls.
- Captured fresh TLS 1.3 server flights with OpenSSL 3.5.10. The
  `ClientHandshakeReplay` benchmark completed for AES-128-GCM, AES-256-GCM
  and ChaCha20-Poly1305. The fixture README records the capture command.
- Ran `./zig build test-unit -Dmodule=uring --summary all -j2` in the
  digest-pinned arm64 qualification image
  `oci.17166969.xyz/fleet/alpine@sha256:2d75a80170d9754876d0afe00242df944d95f78d69098c39b1651fcb5aa789c4`
  (Alpine 3.24.2). The Ctrs guest returned `PermissionDenied` from
  `io_uring_setup` both with seccomp unconfined and in a privileged rerun.
  Each run exited 1 with 2 passed and 32 failed. Runtime qualification needs
  an arm64 Linux guest that permits ring creation.
- The ReleaseSafe zxsh build matched all 161 Z4 closing IDs, all 55 live
  witnesses, and the four exact HTTPS and HTTP/2 selection cases. The base
  and resync sweeps each covered 1,569 files with zero divergences and six
  unmeasured files. Earlier
  witness runs on both the base and the resync intermittently failed in SSH
  command status and HTTP/2 cancellation. The cancellation fixture showed
  `/fast` reaching a different connection from `/slow` when the base failed.
  The full native run exited 1 after 15,877 tests in 1,072 files. It matched
  6,702 passes and 595 skips, with 8,569 unsupported, four differences and
  seven IDs in a rejected file. Ten of 7,307 baseline IDs were lost in this
  run, all outside Z4. The GNU `dd` test hit its 20-second process limit
  while parsing a 10,000-factor argument. The direct invocation also exceeded
  that limit on the base build. The GNU `od` file reached both the 120-second
  candidate and 900-second Rust reference watchdogs while running its wide
  output case. The FIFO `tee` test passed on both builds in a focused rerun.
  The deep-directory `chmod` test hit the macOS path limit in the full run's
  staging directory and passed with a shorter staging path inside the lane.
  The `/dev/ptmx` timestamp changed between reads in the `stat` test, and the
  file passed in focused reruns on both builds.
- The pinned Zig compiler, local package paths, and export gates apply to the
  imported packages. Upstream infrastructure, CI, brand assets and site
  generator changes were skipped. `nix`, `site` and `bs` remain excluded.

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

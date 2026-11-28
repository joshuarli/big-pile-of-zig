# Roadmap

The next campaign makes this repository the library foundation for an
independent Zig implementation of XSH (`laputa-systems/xsh`). The interpreter
itself is a separate repository. Parsing, checking, evaluation, XSH values, effects
and resource semantics never enter this tree. The command corpus written in XSH
stays XSH source and runs against both implementations.

Contract baseline: XSH `88c37ad65c5261e6b0ca11ace62347496119a425`. Only the owner
moves the baseline.

## Decisions

These are settled. Do not reopen them during the campaign.

- **Crypto:** the pure-Zig `native` backend of `libs/tls` is the only production
  backend. No libcrypto ships. OpenSSL, AWS-LC and BoringSSL are allowed only as
  test-lane oracles. `laputa-systems/graviola` is the differential and performance
  oracle (BPOZ-11).
- **TLS 1.2:** a narrow client-only addition to `libs/tls`, with `ianic/tls.zig` as
  the reference and `lalinsky/ztls`'s harness as the tests (BPOZ-59).
- **Codecs:** native Zig first. Vendored C codecs are fallbacks and oracles.
- **macOS trust:** preserve XSH exactly, including that SPKI blocking does not
  apply to native anchors the peer omitted (BPOZ-61).
- **Gating:** each milestone is gated on its own dependency closure. Interpreter
  work for a milestone may start when its gate ticket closes.
- **Runtime:** `zio` is the only runtime. No donor may bring another scheduler or
  event loop.
- **Oracle:** Rust XSH built at the baseline is the behavioral oracle. When XSH's
  observed behavior and a ticket's text disagree, XSH wins.
- **Tooling evolves with the campaign:** `tools/ziglint` and the Zig coding
  standard (`~/usr/dotfiles/base/.agents/standards/zig.md`, repository
  `joshuarli/usr`) are in scope. See [Evolving the tooling](#evolving-the-tooling).
- **Bun supplement:** `docs/bun-supplement.md` records bounded repairs to the
  process, extraction and file-copy paths, and adds SQLite (`libs/sqlite`
  over `vendor/sqlite3`) as the one new capability. SQLite is optional, has
  no XSH surface, and is outside every milestone closure and contract count.
- **Forks:** agents may create `laputa-systems` forks and push draft branches
  there. Opening a pull request outside `joshuarli` and `laputa-systems` needs the
  owner's approval for that pull request.

## Foundation qualification status

The M0–M4 statuses below record implementation and gate wiring, not production
qualification. The review of `4626b36e` found concrete defects in rooted
filesystem confinement, process deadlines, the Linux netlink surface, bounded
operation ownership, TLS 1.2 record construction and protection, SSH rekey
interoperability, exported-package completeness and gate scenarios. BPOZ-73
through BPOZ-83 are the focused repair campaign for those findings; the XSH
interpreter port stays paused until they are resolved on supported native
targets. Native crypto production approval (BPOZ-11) is a separate, explicit
owner step. A milestone being "done" never means its advertised contract was
verified on every supported platform or by an independent peer.
`docs/qualification.md` is the authoritative per-case map from contract cases to
their implementation-driving runners, targets and capabilities; it separates
fixture validation from behavior execution and records which claims remain
unqualified. The root `test-xsh-contract` lane is no longer a pilot: the
committed registry in `tests/xsh-contract/registry.tsv` names every case's
origin and aggregate coverage, `verify` invokes the required runners with
negative controls, and the active root workflow retains evidence tied to the
exact revision and compiler identity.

## Working the campaign

"Continue the campaign" means this loop:

1. Run `todo list --json`. The current milestone is the first one in
   [Sequence](#sequence) with an open ticket that is not blocked. A milestone
   whose remaining tickets are all blocked does not hold back the next one.
2. Pick the first open ticket in that milestone's sequence whose `after` tickets
   are all closed and that is not blocked. Independent tickets may run in parallel
   lanes, each in its own `.work/wt/<ticket>` worktree, under the `orchestrate`
   skill. Only the integrator edits `TODO.md`.
3. Write the contract cases first. Port the XSH cases the ticket names into
   `tests/xsh-contract/<lib>/`, capturing expected observations with
   `scripts/xsh-oracle.sh` once BPOZ-28 exists. Then implement until they pass.
4. Import donors with the [import procedure](#import-procedure).
5. Meet the [definition of done](#definition-of-done), commit with
   `Closes BPOZ-<n>` in the body, push `main`, and run `todo close BPOZ-<n>`.
6. When a milestone's gate ticket closes, set that milestone's status in
   [Sequence](#sequence) to done.
7. Repeat.

Work outside the sequence is out of scope. Other `TODO.md` tickets are done only
when they block a campaign ticket.

### When to stop or skip

Skip a blocked ticket and continue with the next unblocked one. Record the block
by editing the ticket's problem to begin with `Blocked:` and the reason. A ticket
is blocked when it needs one of these:

- The owner's production sign-off for the native crypto backend (BPOZ-11).
- A pull request on a repository outside `joshuarli` and `laputa-systems`.
- A change of XSH baseline, or a deliberate difference from XSH behavior.
- A host capability Docker on macOS cannot supply.

Never weaken an acceptance criterion to close a ticket. If a criterion is wrong,
amend the ticket with the XSH oracle evidence and say so in the commit body. A
donor that fails its own tests, has a non-permissive license, or cannot meet the
runtime decision is replaced by another candidate or by new code; record why in
the commit body. A new donor not listed below is allowed with the same import
procedure and a rationale in the commit body.

Stop the loop when every remaining ticket is blocked. Report the blocked tickets
and what unblocks each one.

### Import procedure

1. Add the donor to the `donors` array in `provenance.json`: URL, commit, license,
   notices, destination, included and excluded paths.
2. Snapshot the included paths unmodified at the pinned commit with
   `scripts/import-donor.py` (BPOZ-29), committed as
   `chore(import): snapshot <donor> at <short-sha>`. Keep fixtures within 5 MiB
   per donor unless the ticket says otherwise. Justify anything larger in the
   commit body.
3. Port to Zig 0.17.1 in its own commit. Run the donor's own tests and record
   pass, fail and skip counts in the commit body.
4. Register the library: local path dependency in `build.zig.zon`, an entry in
   `build/catalog.zig` and its edges in `build/graph_data.zig`. Confirm with
   `./zig build graph`.
5. Make semantic changes in later commits, never in the snapshot or port commits.

New libraries use the homes in the milestone tables. A donor's code lives in the
library that uses it, never under `vendor/`. Only third-party C sources and data
outside the Zig ecosystem live under `vendor/`.

### Definition of done

A ticket is done when all of these hold:

- Its acceptance criteria pass as automated tests registered in the build, and
  the selection runs a nonzero number of tests.
- Its ported XSH contract cases pass, and each case names its origin.
- Its failure paths are tested where they apply: short I/O, cancellation,
  allocation failure, partial progress, and the [qualification
  seams](#qualification-seams).
- `./zig build check`, `./zig build lint` and
  `./zig build test-unit -Dmodule=<lib>` pass. Linux-specific behavior also passes
  in the Linux Docker lane (BPOZ-12).
- An exported library is covered by `./zig build export-check`.
- The library's README states its contract and every known difference from XSH.
- The coding standards gate passes (`standards select --base <revision>`).

### Evolving the tooling

When the same defect class appears in two campaign changes, or review catches
something a rule could have caught, encode it:

- Prefer a `tools/ziglint` rule with positive and negative fixtures and an
  explanation. Run `./zig build lint-proof` and fix or justify every new finding in
  the tree in the same change.
- When the lesson is a judgment a linter cannot check, amend the Zig standard in
  `joshuarli/usr`. Commit and push it there under that repository's own
  instructions. Keep the rule general Zig practice, not campaign bookkeeping.
- An improvement to the Baskingspot `ziglint` that upstream would want is an
  [upstream draft](#upstream-drafts).

### Upstream drafts

A change to a Baskingspot library that qualifies under `docs/provenance.md`
becomes a draft branch in the library's `laputa-systems` fork. List each draft
here with its branch and one line on what it fixes. The owner decides which to
open.

None yet.

## Sequence

Tickets run in this order within a milestone. `after` lists tickets that must
close first.

**M0 — export and qualification.** Status: done. Gate: BPOZ-27.

| Ticket | After |
| --- | --- |
| BPOZ-1 exported build semantics | — |
| BPOZ-5 consumer isolation | BPOZ-1 |
| BPOZ-25 export `zio` | BPOZ-1 |
| BPOZ-26 optional `http` → `quic` edge | BPOZ-1 |
| BPOZ-12 native Linux gates | — |
| BPOZ-27 gate harness and M0 gate | BPOZ-5, BPOZ-25, BPOZ-26 |

**M1 — local interpreter substrate.** Status: done. Gate: BPOZ-51.

| Ticket | After |
| --- | --- |
| BPOZ-28 XSH oracle and contract cases | — |
| BPOZ-29 donor import procedure | — |
| BPOZ-30 fault injection and test utilities | BPOZ-29 |
| BPOZ-45 `libs/digest` | BPOZ-28, BPOZ-29 |
| BPOZ-31 `libs/process` | BPOZ-30 |
| BPOZ-32 `libs/rootfs` confinement and publication | BPOZ-30 |
| BPOZ-33 `libs/rootfs` metadata | BPOZ-32 |
| BPOZ-34 `libs/rootfs` transfer | BPOZ-33 |
| BPOZ-35 `libs/sys` | BPOZ-12, BPOZ-28 |
| BPOZ-36 `libs/json` | BPOZ-28 |
| BPOZ-37 `libs/yaml` | BPOZ-36 |
| BPOZ-38 `libs/toml` 1.1 | BPOZ-36 |
| BPOZ-39 `libs/ini` | BPOZ-36 |
| BPOZ-40 `libs/csv` | BPOZ-36 |
| BPOZ-41 `libs/regex` | BPOZ-28 |
| BPOZ-42 `libs/posix-regex` | BPOZ-28 |
| BPOZ-43 `libs/walk` | BPOZ-32 |
| BPOZ-44 `libs/patch` | BPOZ-32 |
| BPOZ-46 `libs/dirs` | BPOZ-28 |
| BPOZ-47 `libs/datetime` | BPOZ-28 |
| BPOZ-48 gzip and zstd parity | BPOZ-28 |
| BPOZ-49 Unicode policy | BPOZ-28 |
| BPOZ-50 conformance drivers | BPOZ-28 |
| BPOZ-51 M1 gate | every M1 ticket, BPOZ-27 |

**M2 — archives and remaining codecs.** Status: done. Gate: BPOZ-58.

| Ticket | After |
| --- | --- |
| BPOZ-52 XZ and LZMA-alone | BPOZ-48 |
| BPOZ-53 bzip2 | BPOZ-48 |
| BPOZ-54 TAR and ZIP | BPOZ-29 |
| BPOZ-55 CPIO | BPOZ-54 |
| BPOZ-56 verified extraction | BPOZ-34, BPOZ-54, BPOZ-55 |
| BPOZ-57 differential codec fuzzing | BPOZ-52, BPOZ-53 |
| BPOZ-58 M2 gate | every M2 ticket |

**M3 — network, TLS 1.2 and trust.** Status: done. Gate: BPOZ-66.

| Ticket | After |
| --- | --- |
| BPOZ-11 native crypto qualification | — |
| BPOZ-59 TLS 1.2 client | — |
| BPOZ-60 `libs/trust` | BPOZ-28 |
| BPOZ-61 macOS SecTrust | BPOZ-60 |
| BPOZ-62 h2 over TLS | BPOZ-27 |
| BPOZ-63 origin pool | BPOZ-62 |
| BPOZ-64 network runtime and deadlines | BPOZ-30 |
| BPOZ-65 DNS queries | BPOZ-64 |
| BPOZ-66 M3 gate | every M3 ticket except the BPOZ-11 sign-off |

**M4 — native SSH.** Status: done. Gate: BPOZ-72.

| Ticket | After |
| --- | --- |
| BPOZ-67 `libs/ssh` transport | BPOZ-29 |
| BPOZ-71 OpenSSH and Dropbear lane | BPOZ-67 |
| BPOZ-68 agent signing and key parsing | BPOZ-67 |
| BPOZ-69 `known_hosts` | BPOZ-67 |
| BPOZ-70 command execution semantics | BPOZ-67, BPOZ-30 |
| BPOZ-72 M4 gate | every M4 ticket |

## Milestones

Each milestone has its own dependency closure and its own gate. A milestone's
gate is one or more standalone consumer programs. They are built from exported
packages outside the development checkout and use only generic library APIs: no
XSH AST, evaluator state or `Value` type.

| Milestone | Adds | Gate consumers |
| --- | --- | --- |
| M0 | Export and qualification repairs | An exported `tls`, `http` and `zio` consumer making an h2 request over TLS |
| M1 | Local interpreter substrate | Filesystem tool, process supervisor, streaming data transformer |
| M2 | Archives and the remaining codecs | Package unpacker: decompress, list, verified rooted extraction |
| M3 | Network, TLS 1.2 and trust | Package downloader: pooled HTTPS over h2, cancellation, hash check, extraction |
| M4 | Native SSH | Remote runner: strict host checks, authentication, rekey, uncertain submission |
| Later | Interactive shell (`xshi`) | Not yet defined |

### M1: local interpreter substrate

| Capability | XSH requirement | Starting point | Home |
| --- | --- | --- | --- |
| Process ownership | Process groups, sessions, terminal handoff, redirections, concurrent pipe draining, bounded capture, reaping, SIGPIPE, signal dispositions, cancellation escalation, descriptor hygiene. Post-fork setup allocates nothing and takes no lock. | `pedronaugusto/conduit` child ownership, pipes, PTYs, deadlines, reaping, descendant cleanup and its tests. Add stop notification, joining an existing process group, supplementary groups, and a single status owner shared with every other reaper. Process-group, signal-mask and terminal-handoff code from `rockorager/rush` `src/host/RealHost.zig`, plus its job-control test scenarios. Ghostty's `src/pty.zig` and `src/Command.zig` as reference. | `libs/process` |
| Rooted filesystem | Descriptor-relative operations confined by `openat2` on Linux and `O_RESOLVE_BENEATH` on macOS. Staged publication, metadata, ACLs, xattrs, hardlinks, sparse files, collision planning, recovery journal. | `pedronaugusto/airlock` for publication, sync and identity primitives. `pmarreck/xattr_stream` for xattr adapters and size-race handling, with descriptor-based operations added. `pmarreck/difz` `src/native_sparse.zig` and `src/native_acl.zig`, with an explicit allocator ownership contract and descriptor-based ACL operations. Confinement, restoration order and recovery are new. | `libs/rootfs` |
| Linux system surface | Mounts, namespaces, capabilities, cgroups, Landlock, netlink, ioctls, scheduling and limits, accounts. | New. Port only the surface XSH calls. | `libs/sys` |
| Strict JSON | Strict encode and decode, duplicate rejection, numeric ranges, JSON Lines streaming. | `std.json` plus an event adapter. `json5` is not a substitute. | `libs/json` |
| YAML 1.2 | Aliases and merge as XSH supports them, multi-document streaming, bounded input. | `kmoneil/yaml.zig` grammar and emitter, plus a document framer that understands directives, scalars and markers. | `libs/yaml` |
| TOML | TOML 1.1 input forms. | `libs/toml` | `libs/toml` |
| INI | XSH value policy and an emitter. | `ziglibs/ini`, with configurable line limits. | `libs/ini` |
| CSV and TSV | Streaming records, malformed-input errors. | `matthewtolman/zig_csv`, migrated to Zig 0.17.1. | `libs/csv` |
| Text regex | regex-lite syntax, captures, empty matches, replacement. | `zoptia/zoptia0regex` and its Go-derived corpora, adapted to regex-lite semantics. Compare with `pedronaugusto/spectra` and its imported Rust regex corpus before committing to one engine. | `libs/regex` |
| POSIX regex | Byte-oriented BRE and ERE with leftmost-longest matching, as in musl. | The musl-derived engine behind a narrow Zig interface. Never the host `regcomp`. | `libs/posix-regex` with C in `vendor/musl-regex` |
| Ignore-aware walking | `.gitignore` hierarchy, global excludes, `.ignore`, `.fdignore`, hidden-file policy, lazy traversal, raw-byte paths. | `dmtrKovalenko/zlob` | `libs/walk` |
| Diff and patch | Unified and git patch parsing, modes, rooted application. | `pedronaugusto/parallax` for computation. Git header policy and rooted mutation are new. | `libs/patch` |
| Hashes and crypt | MD5, SHA, BLAKE, SHAKE, SM3, checksums and crypt formats. | Pinned `std.crypto`, `deatil/zig-sm3`, and the needed schemes from `jcollie/zig-passlib`. | `libs/digest` |
| Known directories | XDG and platform directories with Rust `directories` naming: qualifier, organization and application, templates, data, state and runtime locations, and unset, empty or relative variables. | `ziglibs/known-folders` plus a naming adapter. | `libs/dirs` |
| Date and time | Calendars and time zones. Locale and `mktime` stay host adapters. | `rockorager/zeit` | `libs/datetime` |
| Gzip and zstd parity | Gzip levels 0–9 with default 6, concatenated members, filename and mtime read and write. Zstd levels −131072 to 22 with default 6. | `libs/compress`. `pedronaugusto/warp` donates gzip metadata and the wide-range zstd encoder. | `libs/compress` |
| Unicode policy | Width, whitespace, case and invalid-byte behavior matching XSH. | `libs/text`, `libs/utf` | existing |

### M2: archives and remaining codecs

| Capability | XSH requirement | Starting point | Home |
| --- | --- | --- | --- |
| XZ and LZMA-alone | Encode and decode, levels 0–9, multiple blocks, filter chains, concatenated members, bounded workspace. Unknown checks are rejected. | `pedronaugusto/warp`. Change its skip of unknown checks to rejection. | `libs/compress` |
| bzip2 | Encode and decode, levels 1–9, concatenated streams. | Single-threaded core of `pmarreck/bzip2z`. | `libs/compress` |
| TAR | Read and create, GNU long names and links, PAX, raw-byte paths. | Low-level reader and writer of `pedronaugusto/hold`. | `libs/archive` |
| ZIP | Read, list, extract, STORE and DEFLATE, seekable input. | Low-level reader of `pedronaugusto/hold`. | `libs/archive` |
| CPIO | Read newc and CRC-newc with payload checksum validation, create newc. | `pedronaugusto/preflight` `src/vm/cpio.zig` newc reader and writer as a seed. Add streaming input, CRC-newc payload validation, metadata, and checks for the filename NUL and 32-bit size fields. | `libs/archive` |
| Verified extraction | Stage privately, publish only after the archive and outer decoder both validate, under entry, output and index budgets, cancellable. | New, on the M1 rooted filesystem. Not `hold`'s extractor, which publishes before the archive is validated. | `libs/archive` |

Vendored C codecs (libbz2, liblzma, libzstd 1.6.0 or later) are fallbacks and
independent oracles, not the plan of record.

### M3: network, TLS 1.2 and trust

| Capability | XSH requirement | Starting point | Home |
| --- | --- | --- | --- |
| TLS 1.2 client | TLS 1.2 and 1.3 with ALPN. | Add a narrow TLS 1.2 client to `libs/tls`: ECDHE, AEAD suites, extended master secret required, no renegotiation, no RSA key exchange. Use `ianic/tls.zig` as the reference implementation. Use the interoperability, BoGo and TLSfuzzer setup in `lalinsky/ztls` as the test harness. | `libs/tls` |
| Certificate trust | Strict root loading, Linux root selection, macOS platform verification, SPKI block policy, root-change detection that rejects new admissions. | macOS: the SecTrust service and verification-job ownership in `pedronaugusto/cloak` (`src/services/macos.zig`, `src/services/Job.zig`). The caller owns the deadline and abandonment. Keep XSH's accepted-policy behavior, and do not extend SPKI blocking to newly visible native anchors. The rest is new, above `libs/tls`. | `libs/trust` |
| h2 over TLS | Concurrent streams on one TLS connection. Cancelling one stream keeps siblings and the connection. | `h2.client.Connection` and `h2.client.Driver`, driven by a single owner of the TLS connection. `h2.client.mux` stays h2c-only. | `libs/http` |
| Origin pooling | Reuse across requests to one origin. | New. | `libs/http` |
| Deadlines and cancellation | Bounded active and pending operations. Deadlines cover admission queues, DNS, connect, handshake and transfer. Exactly one terminal completion per operation. | `zio`, `libs/http` connector. Add a DNS deadline to the plain connector. `LilithSemi/zurl` `lib/zurl-net/bounded.zig` shows how to close a connection that completes after its caller cancelled. | `libs/http` |
| DNS | Host resolution plus explicit UDP A and AAAA queries. | `zio` resolver plus a bounded UDP stub resolver. | `libs/http` |

### M4: native SSH

Home: `libs/ssh`. Starting point: `cataggar/sshz`. From `LilithSemi/zurl` `lib/zurl-ssh/`, take the
agent wire codec and signer interface, the `known_hosts` matcher and the OpenSSH
private-key parser. Apply XSH's policy at that boundary: the explicitly requested
agent identity, one deadline across connect and exchange, rejection of hashed and
certificate-authority records, and file-permission checks in the file-admission
layer. XSH requires the subset in its `docs/ssh.md`:

- Hybrid ML-KEM-768 and X25519 key exchange, plus classical X25519.
- Mandatory strict key exchange. `sshz` negotiates it but also accepts peers that
  do not.
- Rekey thresholds, with the host key verified again at rekey.
- Authentication by an explicit unencrypted OpenSSH Ed25519 key, or by signing
  through a local agent socket. `sshz` only forwards agents today.
- Host trust by explicit fingerprint or `known_hosts` with wildcard, negation,
  port and `@revoked` rules. No trust on first use.
- One command per session, reusable sessions, bounded captures.
- A distinction between not-submitted and submitted commands. No automatic replay.
  A session whose state is uncertain is poisoned.
- Remote termination on cancellation, with bounded cleanup.
- No unconditional C zlib link.

Tests run against pinned local OpenSSH and Dropbear peers plus malformed-peer
fixtures. The shipped client never shells out to either.

### Later: interactive shell

Candidates for the `xshi` profile: `libghostty-vt` (vt-1.0.2) as a terminal
emulator and test oracle, `libvaxis` for terminal input and rendering, and
`gmontana/stanza` for line editing.

## Qualification tooling

These tools test this tree's components, and the external ones test Rust XSH and
the Zig implementation against the same behavior. Bring them in with the first
component they qualify.

| Tool | Use |
| --- | --- |
| `pedronaugusto/shakedown` (`libs/shakedown`) | `FaultIo` and `everyFault` over real `std.Io`: injected errors, short I/O, cancellation, allocation failure, errors after the effect. First targets are archive publication, file replacement, pool cleanup and process collection. |
| `yottayoshida/sideeye` (`tools/sideeye`) | Process-death exploration of real executables, including raw-syscall static binaries on Linux. Run against both implementations. Its judge does not check mode bits, so add metadata checkers. |
| `jcollie/zig-expect` (`libs/expect`) | Bounded PTY and child automation for terminal conformance against both implementations. |
| `tigerbeetle/tigerbeetle` (into `libs/testingx`) | Extract `src/testing/exhaustigen.zig`, `src/stdx/testing/snaptest.zig` and the frozen PRNG in `src/stdx/prng.zig`. |
| `squeek502/zig-std-lib-fuzzing` | Port the DEFLATE-versus-puff and zstd-versus-reference differential harnesses. |
| `sb2bg/marionette` | Deterministic `std.Io` simulation. Pilot against Shakedown on one network or storage component, then keep one. |

## Donor code

Each donor is imported as a snapshot and becomes maintained code in this tree.
Heavy modification is expected. Upstream maturity is not a selection criterion.
Code quality and test assets are. Record each import in `provenance.json` with its
URL, commit, license and notices. Import source and a chosen fixture subset only:
`warp` alone is about 144 MiB, mostly fixtures.

| Donor | Commit | License |
| --- | --- | --- |
| `ianic/tls.zig` | `bd22bcb73f423389441a1de80bf031ef1b623cce` | MIT |
| `lalinsky/ztls` (test harness only) | `4acfdd9f4669d81bce21a6928ce47049fbab15d0` | MIT, AWS-LC notices |
| `jcollie/zig-passlib` (git.jcollie.dev) | `21058855110f88a3b4e5b9fe04cad0a999142cf0` | check at import |
| `laputa-systems/graviola` (crypto oracle, Rust, never shipped) | `6c519493cbb3289f2d9421afaa1f990f727eea01` | Apache-2.0, MIT or ISC |
| `cataggar/sshz` | `fd8b35288b68dcc911408e2ecaa63b1de96fe432` | MIT |
| `pedronaugusto/warp` | `3e4b0131a15fec2fab7d581db4dc9c135f5d986d` | MIT |
| `pmarreck/bzip2z` | `ba7990df85653a2440e5e99b1dc4bbad3345d567` | MIT |
| `pedronaugusto/hold` | `a54a7a0fc1b2174f08bfd4a5f7d552544feb623a` | MIT |
| `pedronaugusto/airlock` | `8019c0e6ed24aa620c62420a98da958a950e5083` | MIT |
| `pedronaugusto/parallax` | `6a2e6d1b8c9f1ad48950f69f456d3d28559f2ac6` | MIT |
| `kmoneil/yaml.zig` | `93c8a60fcf0515d49e5d010596a9389796bb61be` | MIT |
| `matthewtolman/zig_csv` | `06b18644ef293b9b2def9885a9b460026fc420c4` | MIT |
| `ziglibs/ini` | `d5b82337a2a61fd5c985e126ab5e8739660a0e94` | MIT |
| `zoptia/zoptia0regex` | `a8127d6cc368f40f5d60a12c9ce1d62506d4f3ae` | Apache-2.0, Go and Unicode notices |
| `dmtrKovalenko/zlob` | `50335fe9600b196441e846df5c3fa545dce0633d` | MIT |
| `deatil/zig-sm3` | `2d7ae4cfcc608eeac99436d3605e07af12495533` | Apache-2.0 |
| `rockorager/zeit` | `da336369d4e05f9ea38d86c481f269bc2a435560` | MIT |
| `pedronaugusto/conduit` | `17c327065bd2a5b9995654f0c9d6384e89cc9ab8` | MIT |
| `rockorager/rush` | `1da97fbd47cc032fe53c055aa5b51ccb1daa0546` | MIT |
| `pmarreck/xattr_stream` | `e721f368faa9e6e94caf7f1d9bedb5618380f7a4` | MIT |
| `pmarreck/difz` | `7f621a7e6bc79b0f01ed67956366fc57d90facf0` | BSD-3-Clause |
| `LilithSemi/zurl` | `05e334d0dce80cd3e7ce0ca0a8392b79f746da93` | Apache-2.0 |
| `pedronaugusto/cloak` | `cd72aa75da922623af276d5fcec15230acc9640f` | MIT |
| `ziglibs/known-folders` | `c7a8a1974ccf8b5b022ee7f4b13fd734cdd89ae1` | MIT |
| `pedronaugusto/preflight` (CPIO only) | `a496f993e8f6aa74b1818a025b93635624446799` | MIT |
| `pedronaugusto/spectra` | `70a532630a891d5d9e78f999aed03cb16e19da45` | MIT |
| `pedronaugusto/shakedown` | `30e11346e853b9b76beb1f659f07cbca2c18040e` | MIT |
| `yottayoshida/sideeye` | `fdc8c9de6c3ce84153f360fcb19c4c94d36c7dca` | Apache-2.0 |
| `jcollie/zig-expect` (git.jcollie.dev) | `070c6218ebdb37a50f669af5cb532eaddbf685eb` | MIT |
| `tigerbeetle/tigerbeetle` (extracts) | `7d7d78c46bdca3eeeff0ba4e435ed591ca8a397e` | Apache-2.0 |
| `squeek502/zig-std-lib-fuzzing` | `5d75ea81718f0f10f7df810efc4e32c986006f2b` | 0BSD, vendored C licenses separate |
| `sb2bg/marionette` | `a0e2d39eb28c1bcfdbae5c3af21f4e680bb687c8` | MIT |

The commits are the revisions a source audit inspected on 2026-11-25. None was
built here. Rebuild and run each donor's own tests at import before changing it.

`zio` is the only runtime. Conduit depends on `pedronaugusto/reactor` (an evented
`std.Io`) and `pedronaugusto/shuttle` (stackful coroutines), which duplicate
`zio`. Run Conduit over `zio`'s `std.Io`. If it cannot run without `reactor`,
extract its child lifecycle code instead of importing the dependency.

About a dozen donors share one author and were created between September and
November 2026. They share helpers and test infrastructure, so agreement among them
is one source of evidence, not several. Corroborate their behavior with real OS
tests, OpenSSH and Dropbear peers, native trust evaluation, independent codec
implementations and the executable-level tools above.

These were inspected and not adopted:

- `zoptia/zoptia0netlink`: a wire and test donor at most. Its receive path does not
  detect truncation, accumulation has no bound or deadline, and interrupted dumps
  clean up twice.
- Bun: retired. Frozen Zig-era source (`bun-v1.2.23`, `cf13671`) was audited
  and its test suites mined. No code was imported, and the useful scenarios
  are BPOZ tests now. See `docs/bun-supplement.md`; do not reopen Bun as a
  donor without a named defect it would address.
- `werewolf-linux/werewolf`: its mount broker is a reference for mount-descriptor
  operations and credential ordering. Its ACL subset and runit handoff do not cover
  the metadata or PID1 contract.
- `jcollie/zig-dns-client`: TCP connect is outside its timeout and durations
  refresh across retries.
- `safdafang/tape`: requires per-task OS-thread identity and records randomness,
  so authenticated TLS captures can be decrypted.

## Qualification seams

Each donor saves implementation work. Each of these tests decides whether the
resulting component meets XSH:

- A cancelled h2 stream shares a TLS connection with live siblings.
- A later YAML document in a stream is malformed after earlier documents were
  delivered.
- A final archive trailer or outer checksum is corrupt after entries were read.
- An SSH connection fails immediately after command submission.
- A filesystem operation fails after partial progress.
- A codec context's scratch memory is multiplied by concurrent tasks.

## Rust and Zig comparison

The interpreter comparison reports three separate outcomes:

- Compatibility: accepted and rejected programs, outputs, effects, errors, cleanup.
- Product quality: startup, throughput, tail latency, RSS, allocations,
  descriptors, binary size.
- Development experience: clean and incremental builds, edit-to-test time,
  diagnostics, ownership bugs.

Run two comparisons where they apply. A matched-backend comparison uses the same
backend in both implementations, for example graviola for crypto, to isolate language and runtime effects. An
idiomatic comparison uses each ecosystem's native components. State the CPU,
target, optimization and safety mode, allocator and concurrency of every run.

## Out of scope

HTTP servers, WebSocket, HTTP/3, gRPC, DNSSEC and DoH are off this campaign's
critical path. So are ZIP creation, encrypted ZIP, general sparse TAR, SSH
password and keyboard-interactive authentication, SSH PTY, SFTP, forwarding, X11,
`ProxyCommand`, and hashed or certificate-authority `known_hosts` entries.

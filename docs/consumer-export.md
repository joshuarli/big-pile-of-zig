# External consumer packages

The developer checkout and the external distribution have separate acquisition
requirements. A small import must not download the compiler bundle or the whole
monorepo.

## Exported packages

`python3 scripts/export.py` (or `./zig build export`) writes one directory per
library under `zig-out/export/<name>/`. Each package contains:

- the source package's real `build.zig`, copied byte for byte,
- its production `src/` tree,
- production build inputs outside `src/`: `encoding/gen/`,
  `utf/build/pools.zig`, `tracy/vendor/tracy/`, `tls/include/`, the three
  `tls/integrations/*/src` trees, `compress/donor/aegis/src`,
  `dirs/known-folders.zig`, `patch/aegis.zig`, `posix-regex/include`,
  `posix-regex/vendor/musl-regex`, `regex/deps/*/src`,
  `regex/donor/src` and `walk/include`,
- its license, readme, and third-party notices, plus every donor license or
  notice under `donor/`, `deps/` and `tb-donor/` (at most two levels deep),
- a `build.zig.zon` whose name, version, fingerprint, minimum Zig version, and
  lazy dependency markers are the source manifest's values.

The exporter rewrites only local dependency paths in `build.zig.zon` so they
name sibling exports. It does not generate a module wrapper. `.paths` contains
only paths copied into the export. Test fixtures, benchmarks, examples,
documentation, toolchain archives, caches, the root launcher, and unrelated
libraries are absent.

Every library checkout carries an empty `.development` marker at its package
root. Its real build script registers production modules, production options,
and production compile-time inputs first, then inspects that marker. Development
test, benchmark, fuzz, example, demo, probe, corpus, and conformance wiring runs
only when the marker exists. The exporter never copies it, so an exported build
returns before resolving `testingx`, `zio` in `process`, or any other
development-only package. `process` marks `testingx` lazy in its manifest and
uses a lazy lookup behind that return, so no development dependency is resolved
at consumer configure time. `text`'s Unicode database dependency is behind
regeneration and conformance development wiring, so its rewritten `../ucd`
path is never resolved by an ordinary consumer. grpc's `zio` integration
benchmark dependency is likewise development-only and is not exported merely
to satisfy configure.

Production and development wiring were audited across the exported closure.
Every package used by M0–M4 except `process` already returned before resolving
development dependencies; `process` was the exception and is fixed here.
`net` keeps a non-lazy `testingx` manifest entry but resolves it only behind
its development guard, which the M3 gate proves with `testingx` physically
absent. Two libraries remain outside the exported gate closures and need
their own build-script changes. `sys` resolves `testingx` unconditionally and
names test files outside its package. `yaml` registers test files without a
development guard. No exported package's production module imports a development
package.

The export inventory at 2026-12-28 is 52 packages: the 49 catalog libraries,
`apps/zxsh`, `vendor/zio`, and `vendor/sqlite3`. A consumer selects only the
packages it needs for production modules. Lazy markers remain in the manifest
because development checkouts use the same real build scripts.

## Generated package references

`./zig build docs` installs one primary Zig API reference at
`zig-out/docs/<package>/api.json` for every exported library, the ZXSH
interpreter source, and zio. The library roots follow the existing build
catalog, so adding a catalog library with its ordinary `src/root.zig`
automatically includes its reference. The tui root is `src/main.zig`;
ZXSH and zio use their own entry points. This produces 51 primary JSON
references for the current 52-package inventory.

Fifteen secondary references cover public independent module roots that
cannot be expanded by relative import from the primary reference: the
seven protocol modules (`quic/quic-io`, `quic/quic-tls`, `http/http_tls`,
`grpc/grpc_tls`, `tls/tls_nonblocking`, `tls/tls_std`, `tls/tls_ktls`)
and eight donor modules (`dirs/known-folders`, `patch/aegis`,
`patch/parallax`, `walk/dirent`, `walk/walker`, `walk/zlob_flags`,
`walk/zlob_core`, `walk/zlob`). Relative re-exports such as `datetime.zeit`
are already expanded in the primary reference. Development-only test modules
are not part of the export documentation. SQLite3 is a static C-library
export, not a Zig API module: its actual public `sqlite3.h` and packaging `README.md` are
installed under `zig-out/docs/sqlite3/`. No synthetic Zig API is invented
for it.

The references describe BPOZ's checked-out source, including local
divergence from donor repositories. Source links use the BPOZ repository,
with branch `main` by default. Pass
`-Ddocs-source-revision=<commit>` when publishing a revision-bound
reference. Donor origins remain recorded in `provenance.json`.
Docgen's extraction is structural AST documentation, not a target-specific
semantic declaration check. It follows relative imports itself, so the docs
step regenerates the references rather than trusting a stale run-cache
entry. `-Dmodule=<exported-package>` generates the selected package's
references. Generated documentation is a separate
developer artifact and is not copied into the production export archives.

## Measured acquisition

`./zig build export-check` first creates a committed-tree snapshot outside the
development checkout. The snapshot, not the author's working tree, is exported
twice and the two export trees are compared byte for byte. The compiler launcher
and the host compiler archive are copied into the consumer workspace, where the
launcher extracts and verifies its own payload; the consumer does not execute
the development checkout's compiler path.

The check copies `aho-corasick`, `bencode`, `fastmem`, `pg`, `quic`, `stdx`,
`tls`, `tracy`, and `zio` into an isolated closure outside the development checkout,
deliberately omits `testingx`, and builds the fixture under `tests/consumer`
with empty Zig caches. It proves:

- a dependency-free production leaf (`aho-corasick`),
- a shared-dependency diamond (`bencode` and `pg` both use `stdx`),
- exported `stdx` compilation with its `../testingx` package absent,
- `fastmem.copy` and `fastmem.set` execution on macOS arm64,
- a `fastmem` cross-compile for x86_64 Linux, including its dispatch objects,
- importing the `quic-io` module,
- `tracy` with its client enabled through package options,
- `tls` with the OpenSSL backend and approved-algorithm policy selected through
  package options,
- `zio` from its exported package, where a cancelled task finishes with
  `error.Canceled`,
- an exported `http` consumer built without `quic` in its closure; its optional
  h3 edge is off by default and enabled only for the development `-Dh3` lane.

A separate closure holds only the exported `sqlite` and `sqlite3` packages.
The check requires the closure to carry `sqlite3/src/sqlite3.c`,
`sqlite3/src/sqlite3.h` and the public-domain notice, refuses either package
in the other closures and the `sqlite3_open_v2` symbol in the leaf consumer's
binaries, then builds `tests/consumer/sqlite` in ReleaseSafe. It opens a real
database file, inserts bound values, iterates rows, rolls back a failed
transaction, closes and reopens read-only, and prints
`sqlite consumer: 3.54.1 persisted, iterated, rolled back and reopened`. On
macOS arm64 that closure is 11 files, 10104 KiB, and the consumer binary is
2.1 MB in ReleaseSafe and 1.0 MB in ReleaseSmall.

The TLS lane needs the same host libcrypto and pkg-config installation as the
development TLS OpenSSL lane. The December 2026 transport resync's
`export-check` acquired 651 files and **14056 KiB** on macOS arm64.
Checks reject any `../..` escape in exported manifests, any top-level
`toolchain/`, `libs/`, `tests/`, `bench/`, or
`benchmarks/` directory in a package, and any compiler archive or `zig`
executable in the acquired set. The top-level check does not reject
implementation-adjacent files inside a copied production `src/` tree, such as
`fastmem/src/tests/` or `tls/src/bench/`; those are part of the package's real
source tree, not monorepo development payload.

The exported packages use relative path dependencies, which is the vendoring
route for a public consumer of a private development repository. Publishing
immutable archives for external consumers requires a public artifact host and a
separate URL/hash manifest transformation, described under Archive route;
archiving one exported directory by itself does not preserve its sibling
dependency paths.

## Archive route

An exported package can be consumed by URL and hash instead of a relative path
once its manifest is transformed. The check needs no public host: it archives
the exports into a new directory, serves that directory from `127.0.0.1`, and
builds a separate consumer with empty caches.

1. `./zig build export`. Copy each package to a staging directory. In every
   copy delete the lazy `.testingx = .{ .path = "../testingx", .lazy = true }`
   entry, and in a package with a sibling dependency rewrite
   `.stdx = .{ .path = "../stdx" }` to `.stdx = .{ .url =
   "http://127.0.0.1:<port>/stdx.tar.gz", .hash = "<stdx hash>" }`. Zig refuses a
   fetched package whose manifest has a path outside it, lazy or not
   (`error: dependency path outside project`), so the `testingx` entry cannot
   stay. A production consumer never resolves it.
2. `COPYFILE_DISABLE=1 tar -C <stage> -czf <serve>/<name>.tar.gz <name>` for each
   package. On macOS the variable is required: without it `tar` adds a
   `._<name>` entry, the archive no longer has one top-level directory, Zig keeps
   the directory as a level of the package, and the consumer panics with
   `unable to find module`.
3. `ZIG_GLOBAL_CACHE_DIR=<fresh> ./zig fetch <serve>/<name>.tar.gz` prints the hash.
   Archive and hash `stdx` before `bencode`, whose manifest names its hash. `zig
   fetch` and `zig build` take the global cache from `ZIG_GLOBAL_CACHE_DIR`, not
   from a flag.
4. The consumer's `build.zig.zon` names `.url` and `.hash` for each package, and
   `./zig build --build-file <consumer>/build.zig` fetches them into the
   consumer's `zig-pkg/<hash>`.

Result on macOS arm64 with Zig 0.17.1, from `./zig build export` of this tree
(archives served by `python3 -I -m http.server` on loopback):

| Step | Outcome |
|---|---|
| Consumer of `aho-corasick` and `bencode` by URL and hash, `bencode` fetching `stdx` by URL and hash, fresh caches | exit 0, prints `archive consumer: Automaton Reader`; the server saw one request for each of the three archives |
| The same consumer with the last character of the `aho-corasick` hash changed | exit 1, `hash mismatch: manifest declares ...27kB but the fetched package has ...27kG` |
| The same consumer after one line is appended to `aho-corasick/src/root.zig` in the served archive | exit 1, `hash mismatch` against the recorded hash |
| Archives made without `COPYFILE_DISABLE=1`, or with the `testingx` entry left in | exit 1, `unable to find module` or `dependency path outside project` |

The archive of this check hashed to
`aho_corasick-0.1.0-pONOkCtgAQD4ojtyskgPw0JX-z1XFO9b-H5g0qVv27kG`; the hash
depends on the manifest and file contents, so it changes with the tree. A
tampered archive is refused only when the consumer has no `zig-pkg` directory
from an earlier build, because `zig-pkg/<hash>` is trusted once it exists.

The transformation is not yet a script in this repository, and no public host
has been used.

## Milestone gate

`./scripts/gate.sh M0` is the M0 acceptance proof. It reuses `export-check`'s
snapshot isolation: committed `HEAD` is archived into a temporary workspace
outside the checkout, the snapshot's `scripts/export.py` runs twice and the two
exports are compared, and only the exported `crypto`, `http`, `stdx`, `tls`
and `zio` packages plus a consumer-owned compiler copy enter the consumer workspace.

The consumer under `tests/gates/M0/h2-tls` imports `http`, `stdx`, `tls` and
`zio`. TLS resolves `crypto` from the same workspace. Both the consumer's `tls` dependency and the `http`
dependency pass `-Dcrypto=native`: that is the campaign's production backend,
and matching values keep one `tls` package identity, so the gate takes no
`-Dcrypto` option. It runs a loopback h2-over-TLS server on one zio
executor and a client using `http.tls.Client` on the other. Both peers use
`rt.io()`, so zio is the runtime, not a decorative import. The request must
negotiate ALPN `h2`, match the response body and print exactly one line:

```
gate M0: PASS; h2 over TLS via exported tls, http and zio
```

The gate runs the consumer with empty Zig caches, first in place and then
after relocating the entire workspace; each run has its own cache. A macOS
network sandbox denies egress except loopback, and a sentinel `PATH` fails
`curl`, `wget`, `ssh` and `nc`. Both runs deny reads of the original checkout
and of the source snapshot; the relocated run also proves the workspace works
from a different path. As with `offline-check`, this network isolation is
macOS-only: without `sandbox-exec` the gate prints
`gate M0: UNAVAILABLE; sandbox-exec is absent, ...` and exits 1, so Linux verify
evidence records a failed lane with the environment limitation in its log
rather than a silent skip. Acceptance evidence is the fresh and relocated
success lines and the final PASS summary; any other success-line count, failed
run or sentinel hit fails the gate. Unknown milestone arguments exit 2.

`./scripts/gate.sh M1` (or `./zig build gate-m1`) uses the same snapshot,
export comparison, compiler copy, sandbox, sentinel and cache isolation. Its
workspace holds only the exported `csv`, `json`, `process`, `rootfs`, `yaml` and
`zio` packages. Test-only packages are physically absent: `rootfs` resolves
`shakedown` and `process` resolves `testingx` and `zio` only behind their
development guards, so consumer configure does not need either package. Three
consumers under `tests/gates/M1/` import only the production modules:

- `fs-tool` uses `rootfs` on zio's `Io` to copy a confined tree with raw-byte
  names, a symlink, a hardlink pair, an xattr and a sparse file, then interrupts
  a staged publication at a journal boundary and recovers a complete
  destination.
- `supervisor` uses `process` on zio's `Io` to drain a large stdout and stderr
  concurrently, run eight concurrent exchanges whose stdin, stdout and stderr
  all exceed pipe capacity on one executor, join a pipeline, signal and cancel children, race several
  reapers against one status owner, and spawn under descriptor pressure.
- `transformer` uses `json`, `csv` and `yaml` with a chunked reader: JSON Lines
  and YAML deliver earlier values before a later malformed record fails, CSV
  decodes and re-encodes a document and rejects a malformed one, and each
  reader closes at the failure.

Each consumer prints exactly one success line, asserted once per fresh and
relocated run. Both runs deny reads of the original checkout and the source
snapshot, and all network egress except loopback is denied. The gate fails on
any other success-line count, a failed run or a sentinel hit.
For `transformer`, reader-backed streaming is the assertion: no sequence reads
or allocates at construction, the first record arrives before EOF, JSON and CSV
bound lookahead to a reader chunk, YAML decodes a later document only on demand,
a later malformed record fails after an earlier delivery, a fixed field writer
reports backpressure, and a ledger allocator proves cleanup after early drop,
stream close before EOF and a mid-read failure. The fixed success line claims
only those observations; the in-memory CSV document round trip is a separate
codec check.

`./scripts/gate.sh M2` (or `./zig build gate-m2`) uses the same snapshot, export
comparison, compiler copy, sandbox, sentinel and cache isolation. Its workspace
holds only the exported `archive`, `compress`, `extract`, `fastmem`, `rootfs`
and `zio` packages. The exporter copies `compress`'s private `donor/aegis`
production tree and its donor license into the package, so the gate builds the
unmodified export with no repair and no source-snapshot access. The xz and
bzip2 cases below exercise the codec paths that import `aegis`. The single
consumer under `tests/gates/M2/unpacker` imports only `archive`, `compress`,
`extract`, `rootfs` and `zio`:

- it writes a TAR with a directory, two files and a symlink, lists the entries
  and their contents, and refuses a trailer with a nonzero byte;
- it round-trips that TAR through gzip, zstd, xz and bzip2, checks the decoded
  bytes, and requires each decoder to reject a flipped last byte;
- it extracts each decoded TAR with `extract` into a rooted destination under
  entry and output budgets, verifies the published file bytes and link target,
  and extracts the gzip-wrapped TAR through `extract`'s outer decoder;
- a budget refusal, a corrupt TAR trailer, a corrupt gzip trailer, cancellation
  before extraction and cancellation at staging checkpoints all fail without
  publishing a destination or leaving a stage behind.
- `extract.extractFrom` reads the TAR from an unbuffered short-read source
  that withholds the later entries until the manifest is staged, the same
  TAR with a corrupt trailer fails after entries were staged without
  publishing, and the gzip member extracts from the same kind of source.

It prints exactly one success line in each fresh and relocated run.
`./scripts/gate.sh M3` (or `./zig build gate-m3`) uses the same snapshot,
export comparison, compiler copy, sandbox, sentinel and cache isolation. Its
workspace holds only the exported `archive`, `compress`, `crypto`, `digest`,
`extract`, `fastmem`, `http`, `net`, `rootfs`, `stdx`, `tls`, `trust` and `zio` packages;
the `compress` donor input is part of the export and no snapshot is copied in.
`trust`'s exported build script also resolves its own `tls` dependency, so the
consumer resolves `tls` and `http` with the same options; every package in the
closure then shares one native-backend `tls` module. `net`'s `testingx` entry is
never resolved even though that package is absent from the workspace.

The one consumer under `tests/gates/M3/downloader` imports only production
modules:

- `net.Runtime` runs an explicit UDP A query against a loopback fixture with a
  shared deadline, then an unanswered query that times out and a cancelled
  operation; the fixture is the only DNS server the consumer uses.
- `tls.tls12.Client` completes an ECDHE-ECDSA-AES128-GCM handshake with extended
  master secret against a local OpenSSL `s_server` locked to TLS 1.2, checks
  ALPN and reads an HTTP/1.0 response. A LibreSSL peer that omits EMS is not
  accepted; the consumer tries the known OpenSSL binaries in order.
- `trust.Guard` grants an admission, applies the blocked-SPKI check to the leaf,
  rechecks roots after the handshake and completes the admitted transfer. After
  the root file changes, the next admission fails with `RootsChanged`.
- `http.client.pool.Pool` serves two downloads and one aborted h2 stream over a
  single TLS 1.3 connection from an in-process `tls_std` server; pool stats
  require one dial and one shared mux, and a later request reuses it.
- `digest` verifies the downloaded gzip member's SHA-256 against the locally
  computed digest and refuses a flipped byte; `compress` decodes it, `archive`
  built it, and `extract` publishes it into a rooted `rootfs` destination whose
  bytes are read back.
- Two further h2 bodies on the pooled connection stream through a hashing
  reader straight into `extract.extractFrom`, with no whole-body buffer. The
  digest is checked when the last body byte is delivered, so a body whose
  gzip header MTIME was flipped (its CRC still matches) fails before
  publication, its stream is abandoned, and a later request still reuses the
  one dial.

BPOZ-11's native crypto production sign-off is explicitly outside this gate.
The consumer prints exactly one success line in the fresh and relocated runs.
Its composed-transfer evidence is a single absolute deadline from DNS through
connect, handshake, h2 transfer and extraction: the A record feeds the
connector's endpoint, one trust admission supplies the DER roots that verify
the peer, the chain observed from that peer is checked by that admission, and a
changed DNS-ID is refused. Two h2 streams overlap and one is reset mid-body
while the sibling completes on the one shared dial; a flipped gzip checksum is
refused by hash and extraction, with no published destination or staging tree.
The TLS 1.2 peer, DNS timeout and cancel, hash-flip negative control and
root-file change remain separate component checks. The success line's claims
are limited to these assertions.

`./scripts/gate.sh M4` (or `./zig build gate-m4`) uses the same snapshot,
export comparison, compiler copy, sentinel, network sandbox and empty-cache
proof. Its workspace holds only the exported `ssh` and `zio` packages;
`testingx` is named by `ssh`'s lazy manifest entry but is physically absent and
its exported build exits before resolving it. The `remote-runner` consumer
imports only `ssh` and `zio`.
The gate starts a pinned OpenSSH 10.2 container from the committed
`tests/peers/ssh/Dockerfile.openssh`, generates Ed25519 host and user fixtures
inside that pinned image, and passes the mapped loopback port and fixture paths
to the consumer through `BPOZ_M4_*` environment variables. The consumer checks the presented key against an explicit
`SHA256:` pin and a strict `known_hosts` entry, rejects a changed pin before
authentication, authenticates with the unencrypted OpenSSH key, runs a command
on a manually opened session channel, proves a receive-window stall under a
64 KiB window, and classifies a lost framed command as `submitted` while a
locally refused command stays `not-submitted`. No replay is admitted after
poisoning. The rekey scenario uses the exported `SshzServer` over a loopback
socket against the same exported client: a 64 KiB key-lifetime threshold drives
more than one key exchange, and the client rebinds the initially accepted host
key at rekey. OpenSSH cannot serve that case because its rekey KEXINIT omits
the strict-KEX marker, which this client requires in every negotiation. The
M4 consumer builds in `ReleaseSafe`: a Debug build overflows the stack in the
exported private-key parser used by that in-process server.
The single success line is asserted once in both the fresh and relocated run.
The relocated run denies reads of the original checkout, egress is denied
except loopback, and a sentinel `PATH` fails any external fetch or SSH tool.
A missing Docker daemon or image build failure fails the M4 gate rather than
skipping it.

BPOZ-80 adds the independent-peer rekey proof to this gate. The same consumer
now runs a fifth scenario that lowers the client's key lifetime to 64 KiB,
keeps a bulk command's channel traffic flowing, and requires the host key to
stay bound and both key epochs to advance after rekey against the pinned
OpenSSH peer. The in-process `SshzServer` rekey remains as supplementary
coverage of both directions and epoch boundaries; it is no longer the only
rekey evidence. The Debug stack overflow in the exported private-key parser is
resolved, so the M4 consumer runs in both Debug and ReleaseSafe even though the
gate keeps `-Doptimize=ReleaseSafe` for release parity. A separate lane under
`libs/ssh/test` drives client- and peer-initiated rekeys against pinned
OpenSSH and Dropbear peers.


## Re-running

```
./zig build export
./zig build export-check
./scripts/gate.sh M0
./scripts/gate.sh M1
./scripts/gate.sh M2
./scripts/gate.sh M3
./scripts/gate.sh M4
```

`export-check`, `gate`, `gate-m1`, `gate-m2`, `gate-m3` and `gate-m4` are all part of
`./zig build verify`.

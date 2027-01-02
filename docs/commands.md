# Commands

Run builds and checks through the repository launcher. `make test` and
`make lint` run the same entry points as CI. By default, it extracts the
pinned compiler into `.work/toolchain/`. It passes the selected compiler's
`ZIG_LIB_DIR` and `ZIG_EXE` to every child process.

```
./zig version
./zig build check
./zig build test-unit
./zig build test-unit -Dmodule=stdx
./zig build test-unit -Dmodule=walk
./zig build test-unit -Dmodule=posix-regex
./zig build test-unit -Dmodule=process
./zig build test-unit -Dmodule=dirs
./zig build test-unit -Dmodule=trust
./zig build --build-file libs/trust/build.zig test-sanitizer
./zig build test-unit -Dmodule=patch
./zig build test-unit -Dmodule=datetime
./zig build test-unit -Dmodule=tui
./zig build test-unit -Dmodule=net
./zig build test-xsh-contract
./zig build test-component
./zig build test-integration
./zig build test-e2e
./zig build lint
./zig build lint-proof
./zig build docs
./zig build bench -Dmodule=fastmem
./zig build bench -Dmodule=process -Doptimize=ReleaseFast
./zig build fuzz -Dmodule=http
./zig build fuzz -Dmodule=http -Doptimize=ReleaseSafe -Dfuzz-runs=10K
./zig build fuzz -Dmodule=fuzz
./zig build test-fuzz-lane
./zig build graph
./zig build export
./zig build export-check
./scripts/gate.sh M0
./scripts/verify-ssh-peers.sh
./zig build gate
./scripts/gate.sh M1
./zig build gate-m1
./scripts/gate.sh M2
./zig build gate-m2
./scripts/gate.sh M3
./zig build gate-m3
./scripts/gate.sh M4
./zig build gate-m4
./zig build gate-z0
./zig build zxsh-parity
./zig build zxsh-progress
./zig build zxsh-cross
./zig build zxsh-endings
./zig build offline-check
VERIFY_EXECUTION=native ./zig build verify
(cd libs/tls/conformance && ../../../zig build tls12-client -Dcrypto=native)
(cd libs/tls/conformance && ../../../.work/tmp/venv/bin/python -m pytest -v -rs tests/test_tlsfuzzer_client.py)
./zig build qualification-vectors
./zig build qualification-differential
./zig build qualification-timing
QUALIFY_OPTIMIZE=ReleaseFast ./zig build qualification-bench
QUALIFY_OPTIMIZE=ReleaseFast ./zig build qualification-handshake
./zig build qualification-all
```

For serial native Debug builds of ZXSH on Linux, use the same private
scratch directory from each trusted worktree on the same host. Set
`cache` once in the first checkout and keep its absolute value when
changing directories.

```sh
cache="$PWD/.work/tmp/zxsh-dev"
ZIG_GLOBAL_CACHE_DIR="$PWD/.work/zig-global" python3 -I scripts/zxsh-build-cache.py "$cache"
```

The wrapper runs the current checkout's `./zig build zxsh-build -j1` and
installs into that checkout's `zig-out/bin`. The wrapper uses stable paths
for the build and keeps private copies of the C source and header trees.
It compares their bytes on each invocation so unchanged files keep their
inodes. It rejects symlinks within those trees and links other inputs
directly to the invoking checkout. Zig still checks the staged inputs,
including uncommitted changes. A second invocation using the same scratch
directory fails while the first holds its lock.
Keep the sources fixed during a build and give each worktree its own
global cache. Use the ordinary build for debugging with absolute source
paths, since the links follow the last checkout built. Gates use their
usual commands.

For a focused ZXSH edit, select app tests by a case-sensitive name substring.
Use the same target and native fixture settings as the full app test run.

```sh
./zig build --build-file apps/zxsh/build.zig -Dtarget=x86_64-linux-musl -Dnative-tests=true -j1 --summary all test-focused -Dtest-filter='a list fallback fixes'
```

`test-focused` rejects missing or empty filters and fails with
`NoMatchingZxshTests` if no named test matches. The count includes one
unnamed test that loads the test modules and checks for matches. A new
filter creates a separate test binary in the local Zig cache. The ordinary
`test` step always runs the full suite, even when passed `-Dtest-filter`.

To reuse focused Linux Debug builds across worktrees, give each existing
build slot a separate persistent scratch directory. Use the same absolute
`scratch` path in all checkouts. Run this inside the assigned slot, with
`slot` set to its number.

```sh
ZIG_GLOBAL_CACHE_DIR="$PWD/.work/zig-global" python3 -I scripts/zxsh-build-cache.py \
    "$scratch/focused-$slot" --test-filter 'a list fallback fixes'
```

The filter selects the focused command above. It does not install artifacts.
The wrapper stages the app build files alongside the C inputs so relative
dependencies resolve inside that slot. Keep focused slots separate from
the native installation scratch directory. A slot stays locked until Zig
exits. Different slots can run at the same time in different checkouts.
Focused builds default to the checkout's `.work/zig-global` when
`ZIG_GLOBAL_CACHE_DIR` is unset. Never share that directory concurrently.

Use a free staged slot when switching to a checkout that has never built
in that slot. When returning to a checkout with warm Zig artifacts, use
its existing local cache if the staged slot is busy. Both routes reuse the
apps, SQLite and C translations on return visits. A queued build can spend
longer waiting for a slot than it spends compiling and running the test.

For ordinary standalone library and tool builds, the same helper has an
opt-in package mode. Assign a dedicated absolute slot once, then keep it
across worktree switches. For example, the measured docgen fast build:

```sh
cache="$PWD/.work/tmp/docgen-dev"
ZIG_GLOBAL_CACHE_DIR="$cache/global" python3 -I scripts/zxsh-build-cache.py \
    "$cache" --package tools/docgen --step install --optimize ReleaseFast
```

This runs the invoking checkout's pinned launcher with
`--build-file tools/docgen/build.zig -Doptimize=ReleaseFast install -j1`,
using the slot's stable source and local cache paths, and installs into
`tools/docgen/zig-out` of the invoking checkout. The package build files
and the existing C inputs are copied into the staged tree; unchanged copies
keep their inodes. Other source links follow the current checkout, so keep
it fixed for the duration of the locked build. The explicit `$cache/global`
is private to this one locked slot; when unset, the wrapper uses the
checkout's `.work/zig-global` as for focused app tests.

Package mode accepts an actual direct `libs/<package>` or `tools/<package>`
with regular build files and local staged dependencies. The only supported
steps are ordinary `install` (default), `check`, and `test`; use a step the
package declares. The optimization option is optional (`Debug`, `ReleaseSafe`,
or `ReleaseFast`). It cannot be combined with the focused app filter or
arbitrary build flags. It rejects obvious dependencies on checkout Git state
or root inputs not staged by the helper; use the ordinary build for such a
package, for absolute source paths, and for all qualification gates. A
package's slot belongs to that package only, not to ZXSH builds or another
package. Cache, source and install paths must not alias.

The stable-path experiment demonstrated cache reuse for identical docgen
inputs, not for all packages. This helper remains an opt-in development
optimization. Do not use a staged build as a qualification receipt.

The pinned Zig 0.17.1 already uses the self-hosted ELF backend for native
x86-64 Debug. A separate native incremental Watch probe passed filesystem
capability and ordinary edit controls: the compiler emitted the updated
binary, but Maker reused its installed artifact because size/mtime/mode
were unchanged. The installed executable therefore ran stale code. Do not
use Watch install output for development or qualification on this pin;
retain the private package cache helper. Incremental C/header changes are
also unsupported after prelink. Reproducer and exact output/hash evidence
are retained on the Watch probe evidence branch at 05e6d2d9.

`test-unit-<module>` names the same package-owned lane that
`test-unit -Dmodule=<module>` selects; `fuzz-http` likewise names the HTTP
corpus lane selected by `fuzz -Dmodule=http`. They exist so one build
invocation can aggregate several module lanes without a module filter; use the
filtered form when iterating on one module manually.

To qualify an owned Zig 0.17.1 candidate, verify its archive against a trusted
producer manifest and extract it into a private directory. Use the absolute
installation prefix containing `bin/zig` and `lib/zig`. Record the payload
digest from that verified extraction before running the checks.

```sh
export ZIG_CANDIDATE_PREFIX=/absolute/path/to/extracted-zig
export ZIG_CANDIDATE_PAYLOAD_SHA256=$(
    cd "$ZIG_CANDIDATE_PREFIX" &&
    find . -type f -exec sha256sum {} + | LC_ALL=C sort | sha256sum | awk '{print $1}'
)
./zig version
./zig build check
```

Keep the extraction unchanged while using it. The launcher checks the candidate's
file contents and compiler version on each invocation. Unset both
variables to select the pinned release bundled in the checkout.

The TLS conformance subproject invokes the same launcher by relative path. Its
TLS 1.2 client-mode tlsfuzzer conversations require `tlslite-ng` and
`tlsfuzzer` in the lane venv; setup and recorded results are in
`libs/tls/conformance/README.md`.

The TLS 1.2 RFC 7905 ChaCha record-layout regression is a unit test in
`libs/tls/src/tls12/Client.zig`. With the record construction at reviewed
revision `4626b36e`, the same independent ChaCha conversation fails in
`ExpectFinished` with tlslite-ng's `TLSBadRecordMAC`; the negative-control
procedure is recorded in `libs/tls/conformance/README.md`.

`./zig build graph` marks an optional dependency edge with a trailing `?`, as
in `http`'s `quic?`. `check` is the fast offline gate: compiler pin, local path
dependencies, excluded brand assets, graph generation, and `zxsh-cross`, which
compiles `zxsh` and `zxsht` for `aarch64-linux-musl` and `x86_64-linux-musl`
(about 36 s cold on native macOS arm64, under 2 s cached). A cross target given
without a CPU, or with the baseline CPU, builds for the fleet floor
(armv8-a+crypto, x86-64-v3 with AES, PCLMUL and ADX): below it `std.crypto`
selects its software AES, which does not compile with the pinned Zig.
Formatting is deliberately not a required gate.
`-Dmodule=<name>` restricts a leaf step. Unknown names and selections with no
compatible work fail. The unfiltered build includes the root cross-module
tests. HTTP also provides filtered integration and end-to-end lanes.
`test-unit -Dmodule=http` builds `libs/http/tests/h2_tls_mux.zig` as a standalone
consumer of the exported `crypto`, `http`, `tls`, `tls_std` and `stdx` packages. It drives
twenty concurrent streams, cancellation, a peer reset and a stalled reader over
one h2 connection against an in-process loopback TLS server. It also builds
`libs/http/tests/pool.zig`: scripted h1 connections prove sequential and
concurrent reuse, origin isolation, stale retirement, pool bounds and
cancellation, and a loopback TLS server proves concurrent h2 requests share one
connection. `./zig build test-xsh-contract` replays the `tests/xsh-contract/http`
pool cases recorded from XSH `88c37ad`.
`verify` checks unsupported selections and prints the build summary for each
required lane. It refuses to run without an execution attestation:
`VERIFY_EXECUTION=native` on an ordinary native host, `VERIFY_EXECUTION=emulated`
when the compiler runs under a translator such as Rosetta. The attestation is
recorded in the run's `results.json`.

`./zig build export` copies production consumer packages to `zig-out/export/`.
`./zig build export-check` builds an external consumer from a copied closure.
`./scripts/gate.sh M0` (or `./zig build gate`) runs the milestone gate: a
standalone exported-package consumer that makes an h2 request over TLS against
an in-process loopback server on the zio runtime. It rejects unknown milestone
arguments with exit 2. The gate archives committed `HEAD` into a temporary
workspace outside the checkout, exports packages from that snapshot, copies
only `crypto`, `http`, `stdx`, `tls` and `zio` plus a consumer-owned compiler.
It runs the consumer twice with empty caches: once in place and once after relocating
the whole workspace. A macOS network sandbox denies egress except loopback,
and a sentinel `PATH` fails any external fetch tool. Like `offline-check`, this
network isolation is macOS-only: on a host without `sandbox-exec` the gate
prints `gate M0: UNAVAILABLE; sandbox-exec is absent, ...` and exits 1, so a
Linux `verify` run records a failed `gate` lane with that environment
limitation in its log instead of silently skipping it.
`./zig build offline-check` runs the documented build, test, lint, docs,
graph, HTTP corpus replay and export lanes from a committed checkout under
the macOS network sandbox. Tests can use loopback and Unix sockets scoped
to the disposable checkout. A second relocated checkout runs compiler
selection, static checks, the stdx and component tests, and graph reporting
with independent caches and original-checkout reads denied. The gate records
each lane, reports the Linux-only fastmem benchmark as unavailable, and
checks rejection of both a modified extracted tree and a corrupted archive.
BPOZ-86: the sandbox profile grants `file-write-setugid`. Without it macOS
`sandbox-exec` silently masks the `0o7000` mode bits on `fchmod`: a probe that
calls `fchmod(fd, 0o4750)` gets return code 0 and reads back `0o750`, so the
recorded `metadata-preserve-attributes` case failed in both sandboxed phases
while the same case passed outside the sandbox. The owner comparison in
`preservation.apply` was not involved: source and destination both reported
uid 501 and gid 20. Each phase checks the capability inside the sandbox before
its lanes and prints UNAVAILABLE with the resulting file mode if a host cannot
preserve setuid; a masked chmod is never counted as a pass.
`test-unit-offline` excludes the zio vendor suite, which uses public DNS.
`test-unit` includes it.
`./scripts/gate.sh M1` (or `./zig build gate-m1`) runs the M1 gate with the same
snapshot isolation, sandbox, sentinel and fresh/relocated cache proof as M0.
It copies the exported `csv`, `json`, `process`, `rootfs`, `shakedown`,
`testingx`, `yaml` and `zio` packages into the consumer workspace, then runs
three consumers under `tests/gates/M1/`: `fs-tool` copies a rooted tree with
raw-byte names, a symlink, a hardlink pair, an xattr and a sparse file and
recovers an interrupted publication; `supervisor` drains concurrent large
output, joins a pipeline, signals and cancels children, races reapers and
spawns under descriptor pressure; `transformer` reads JSON Lines, CSV and YAML
through a chunked reader, delivers records before a later malformed one and
closes early. Each consumer must print its one success line exactly once in
both the fresh and relocated run. Unknown milestone arguments exit 2.

The `fs-tool` xattr uses the native name `user.bpoz.gate`. Linux requires an
xattr namespace and rejects an unprefixed name with ENOTSUP; macOS has no
namespaces and accepts the dotted name directly. The consumer sets it on the
source file and reads it back from the copied file with the exact value in
both the fresh and relocated run, so the namespace prefix is part of the gate
contract rather than a platform-specific skip.

The `transformer`'s reader-backed evidence is separate from its in-memory CSV
document round trip. Constructing the JSON Lines framer, the CSV
zero-allocation stream parser and the YAML document stream consumes no bytes
and allocates nothing. Each source delivers a first record while unread bytes
remain; the JSON and CSV framers bound lookahead to the reader's chunk size and
the YAML stream decodes a later document only when asked. A later malformed
record fails after an earlier one was delivered in all three codecs. A fixed
field writer too small for a CSV field reports backpressure. A ledger allocator
confirms that dropping a delivered record, closing a YAML stream before EOF and
a source that fails mid-read leave no live allocation. The fixed success line
asserts only those observations.
The supervisor consumer also joins a leader's process group with two spawned
members, verifies their group membership, signals and escalates the whole group
from the leader's status owner, and races four synchronized waiters against one
shared child so overlapping reapers must agree on a single status.

All four waiters start directly and record their entry timestamps; the delayed
child sleeps 0.2 s and each waiter must enter within 100 ms of launch. No waiter
waits on a counter that only it can advance, so a stalled waiter cannot leave
the child unreaped.

Every supervisor wait is bounded: 15 s for each large-output drain and the
pipeline join, and 5 s for the signal, process-group, same-child and
descriptor-pressure waits. The consumer's worst-case wait budget is 55 s;
three standalone macOS arm64 runs took 3.1 s, 9.2 s and 3.1 s. Bounded
qualification runs of `./scripts/gate.sh M1` on macOS arm64 and
`./scripts/gate-linux.sh M1` in the digest-pinned `alpine:3.23` linux/arm64
container each exited 0 with seven PASS lines (three consumers in the fresh
run, three in the relocated run and the gate summary), zero failures and zero
skips: 174 s under a 300 s timeout on macOS and 192 s under a 480 s timeout in
the container.
`./scripts/gate.sh M2` (or `./zig build gate-m2`) runs the M2 gate with the same
snapshot isolation, sandbox, sentinel and fresh/relocated cache proof. It copies
the exported `archive`, `compress`, `extract`, `fastmem`, `rootfs`, `shakedown`
and `zio` packages, then runs `unpacker` under `tests/gates/M2/`. That consumer
writes a TAR archive with `archive`, lists its entries, round-trips it through
gzip, zstd, xz and bzip2 with `compress`, and verifies extraction with `extract`
and `rootfs` on zio's `Io` under entry and output budgets. Corrupt tar and gzip
trailers, budget refusals, cancellation before extraction and cancellation at
staging checkpoints must publish nothing. Its one success line must appear once
in each run. Unknown milestone arguments exit 2.
`./scripts/gate.sh M3` (or `./zig build gate-m3`) runs the M3 gate with the
same snapshot isolation, sandbox, sentinel and fresh/relocated cache proof. It
copies the exported `archive`, `compress`, `crypto`, `digest`, `extract`,
`fastmem`, `http`, `net`, `rootfs`, `shakedown`, `stdx`, `tls`, `trust` and `zio`
packages, then restores `compress`'s private `donor/aegis` snapshot as in M2. The single
consumer under `tests/gates/M3/downloader` drives one zio runtime and one
threaded I/O runtime: a loopback UDP fixture answers an A query through `net`'s
bounded runtime while a second name proves a shared deadline times out and a
third operation proves cancellation; the owned Python Rustls peer locked to TLS 1.2
completes a `tls.tls12.Client` conversation with ALPN and an HTTP/1.0 response;
a `trust.Guard` grants one admission, applies the SPKI check to the leaf,
rechecks roots after the handshake and refuses a later admission after the root
file changes; and a pooled h2-over-TLS 1.3 server serves two downloads and one
cancelled stream over one connection. The downloaded gzip member is
SHA-256-verified (a flipped byte is refused), decompressed and extracted with
`extract` into a rooted `rootfs` destination whose published bytes are read
back. Its one success line must appear once in each run. BPOZ-11's native
crypto production sign-off is not part of this gate.
The downloader's composed-transfer evidence is one absolute deadline from the
DNS A answer through connect, TLS handshake, transfer and extraction. The A
record's value becomes the connector's endpoint, roots released by one trust
admission build the client's trust bundle, the certificate chain observed from
that peer is checked by the same admission, and a changed DNS-ID is refused
under those roots. Two h2 streams overlap: one is reset after only a prefix of
a 256 KiB body has been read while its sibling finishes on the single dial and
shared mux. The downloaded gzip member is
hash-checked, decompressed, extracted and read back; a flipped checksum byte is
refused both by the hash and by extraction, which publishes no destination and
leaves no staging directory. The TLS 1.2 peer conversation, the unanswered DNS
name's timeout and cancellation, the hash-flip negative control and the
root-file change are separate component checks, not composed-transfer evidence.
The fixed success line names pooled h2, TLS 1.2 and 1.3, trust admission, DNS
deadlines, hash verification, decompression and rooted extraction exactly as
those observations support them.

`./scripts/gate.sh M4` (or `./zig build gate-m4`) runs the M4 gate with the
same snapshot isolation, sentinel, sandbox and fresh/relocated cache proof. It
copies the exported `ssh`, `testingx` and `zio` packages into the consumer
workspace. The single `remote-runner` consumer under `tests/gates/M4/` uses the
exported client over loopback against a pinned OpenSSH 10.2 container started
by the gate from `tests/peers/ssh/Dockerfile.openssh`. The peer address, user
and fixture paths reach the consumer through `BPOZ_M4_*` environment variables.
It rejects a changed host key, accepts the exact `SHA256:` pin and
`known_hosts` entry, authenticates with an explicit Ed25519 key, stalls a
transfer under a small channel window, and separates a not-submitted command
from a submitted one that poisons its session after the transport is lost.
Rekey is driven against an in-process `SshzServer` from the same exported
package over a loopback socket: OpenSSH does not send the strict-KEX marker on
a rekey KEXINIT, which the strict client rejects by design. The M4 consumer is
built with `-Doptimize=ReleaseSafe`; a Debug build overflows the stack in the
exported private-key parser used by the in-process server. The consumer must
print its success line exactly once in both the fresh and relocated run. A
missing Docker daemon is reported as unavailable and fails the M4 gate rather
than skipping it.
`verify` invokes the offline gate and all five milestone gates as part of the
full run; `gate`, `gate-m1`, `gate-m2`, `gate-m3` and `gate-m4` record their build
jobs in `results.json` like the other lanes.

`./scripts/gate.sh Z0` (or `./zig build gate-z0`) builds `apps/zxsh` from its
exported dependency closure with the same snapshot isolation, sandbox and
fresh/relocated cache proof. The exported binary checks, verifies and runs a
smoke script that uses regex captures and prints the success line.

`scripts/zxsh-parity.py` needs Python 3.11 or later as `python3`; macOS's
`/usr/bin/python3` (3.9) is refused with a message.

`./zig build zxsh-parity` runs `scripts/zxsh-parity.py`: its negative
controls, then every case in `apps/zxsh/parity/selection.tsv` under Rust XSH
built at the compatibility target in `apps/zxsh/compat/pins.json` and under
zxsh, then sweeps every `.xsh` file at the target that is safe to run as a
script (snippets, fixtures and native test files), each of which must match
or be refused as `zxsh.unsupported` before running. Each run writes a
receipt, and evidence for every case that did not match, under
`.work/tmp/zxsh-parity/`; `apps/zxsh/README.md` describes the verdicts.
It builds that XSH in `.work/tmp/xsh-oracle/rev-TARGET` from `$XSH_REPO`
(default `~/repos/laputa-systems/xsh`).

`./zig build zxsh-endings` checks what zxsh does when a script ends, fails or is
stopped by a signal: its exit status, what it prints, and the commands, files,
locks and processes that it starts or leaves behind. It compares that with XSH
at the compatibility target, takes about a minute and exits with 0 only if every
script does what is expected. A release has to pass it. For a zxsh that is built
already, run `python3 -I scripts/zxsh-endings.py PATH/TO/zxsh`. It needs Linux,
Python 3.11 and `flock`. [How a script ends](zxsh-endings.md) has the rules, the
limits of the check and the commands for the model itself.

Check XSH distance weekly and before each ZXSH integration batch.
Refresh the tracking ref first. The distance check reads local Git history
and needs no compiled oracle.

```sh
export XSH_REPO="$HOME/repos/laputa-systems/xsh"
git -C "$XSH_REPO" fetch --no-tags origin refs/heads/master:refs/remotes/origin/master &&
  scripts/qualification-xsh.sh scripts/zxsh-drift.xsh --check-distance
```

At 250 new commits the check exits 1. Prioritize the full comparison below
and select a candidate before starting another feature batch. If history
diverged, reconcile the refs first. Stage the candidate separately, obtain
pin approval, replay unchanged Buildlib and Repomod and qualify Linux twice.
Compare protected IDs, changed contracts and both frontier runs before
integration. Keep earlier inventories and ratchets. A shorter distance
still warrants comparison when a fleet workload adopts new XSH behavior.
Run `scripts/qualification-xsh.sh scripts/test-zxsh-drift.xsh` to test the
review threshold, selection, reports, failures and interruption. The offline
check exercises the policy with fixed Git responses. Both Linux offline shards
and the macOS offline check test the CLI on a temporary Git history during
checkout preparation, before entering the Git-free sandbox. The pinned Rust
runtime is acquired before isolation and staged for the isolated check.
For an already staged executable, set `BPOZ_DRIFT_XSH` to its absolute path;
the check verifies it against the qualification runtime lock.

`scripts/qualification-xsh.sh scripts/zxsh-drift.xsh` compares the pinned target with a later
XSH revision without moving the pin. It is read-only and needs an exact
detached worktree and host verification `xsht` for each revision. Its text
report summarizes source, native-test, API, semantic-source and XSHT-help
drift; `--json` writes one schema-1 object for agent use. Pass `--replay`
with the output of `XSH_ORACLE_REVISION=REV scripts/xsh-oracle.sh check`
to classify recorded foundation observations. Exit 0 means the comparison
was produced, not that the revisions agree. Use the report to choose small
compatibility batches; do not retarget the qualification pin merely because
upstream moved.

For Linux x86-64, restore the qualified Rust binaries on the executor before
starting the fixture. Set `XSH_REPO` to the absolute path of the mounted XSH
clone. For the frozen-witness tests this clone must also contain the
checkpoint named by `CHECKPOINT` in the pinned
`dev/performance/corpus/frozen_witness_corpus.xsh` (tag `typing-inference-1040`).
The runner copies that commit locally into a shallow repository for those
tests alone. The first restore uses GitHub CLI (`gh`) and a detached worktree.
Subsequent restores verify the local files offline. The release tag includes
the SHA-256 of the committed receipt, which also authenticates the inventory
and all three binaries. The restore refuses to replace conflicting files.
Use the same pinned `Dockerfile.test` for build gates and standalone runs.

```sh
python3 -I scripts/zxsh-inventory.py --restore-linux-reference
pin=$(jaq -r .target apps/zxsh/compat/pins.json)
inventory="apps/zxsh/compat/inventory/linux-x86-64-musl/$pin"
tag="zxsh-reference-$(sha256sum "$inventory/reference.json" | cut -d' ' -f1)"
oracle="$PWD/.work/tmp/xsh-oracle/$tag"
image=$(docker build --quiet --platform linux/amd64 -f "$oracle/Dockerfile.test" "$oracle")
export ZXSH_PARITY_FIXTURE_CONTAINER=bpoz-linux-fixtures
docker run -d --init --platform linux/amd64 --name "$ZXSH_PARITY_FIXTURE_CONTAINER" \
  -v "$PWD:$PWD" -v "$XSH_REPO:$XSH_REPO:ro" -w "$PWD" "$image" \
  sh -ec 'apk add --no-cache openssl=3.5.10-r0; exec tail -f /dev/null'
./zig build zxsh-parity -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe -Dzxsh-milestone=Z5
```

The reference at `b2930301` has no source-built verification release. `scripts/zxsh-reference.xsh` builds
it from source in XSH's own test image on the independently pinned Stuff XSH runtime.
The runtime and source driver are mounted read-only for the native suite; the native
runner sets numeric uid/gid/groups 1000, umask 0022 and appends both output streams to
one log using typed process commands. The existing inventory and parity oracle
implementations stay unchanged. Historical reference receipts identify the original
shell driver verbatim. Below `/srv/zxsh-reference` the build
gives the bytes that the inventory names, about 15 minutes on four cores. Copy
them to where the restore looks, which then verifies them and downloads nothing.

```sh
revision=b29303014216eda9e3ec3625f37d1b89d9003c34
git clone https://github.com/laputa-systems/xsh /srv/zxsh-reference/xsh
git -C /srv/zxsh-reference/xsh checkout --detach "$revision"
# STUFF is a clean Stuff checkout at the recorded policy revision.
test "$(git -C "$STUFF" rev-parse HEAD)" = fc0581bcff6da98bc236730fcad6f1604d6a6f57
"$STUFF/fleet/xsh" scripts/zxsh-reference.xsh build "$PWD" /srv/zxsh-reference "$revision"
inventory="apps/zxsh/compat/inventory/linux-x86-64-musl/$revision"
oracle="$PWD/.work/tmp/xsh-oracle/zxsh-reference-$(sha256sum "$inventory/reference.json" | cut -d' ' -f1)"
verification=target/x86_64-unknown-linux-musl/verification
git -C "$XSH_REPO" worktree add --detach "$oracle" "$revision"
mkdir -p "$oracle/$verification"
cp "/srv/zxsh-reference/xsh/$verification/"{xsh,xsht,xsh-test-helper} "$oracle/$verification/"
```

Only for an approved requalification, build a fresh Rust reference in a
separate clean worktree at the pin. Never rebuild over the retained files.
Set `oracle` to the new worktree before running the build.

```sh
docker exec "$ZXSH_PARITY_FIXTURE_CONTAINER" sh -ec \
  "cd '$oracle' && cargo build --locked --profile verification --target x86_64-unknown-linux-musl -p xsh -p xsht --bin xsh --bin xsht --bin xsh-test-helper"
```

From the clean checkout root, run the suite as the non-root container user
`compat` (uid 1000). Set `scratch` to an absolute, writable directory outside
`/tmp`, such as the workspace's `.work/tmp`. XSH's `dev/tests/test-consolidation-prepare.xsh`
rejects artifacts under `/tmp`. Record the absolute directory outside
`/tmp` in the reference provenance at `environment.native_run.tmpdir`.

```sh
TMPDIR="$scratch" ./target/x86_64-unknown-linux-musl/verification/xsht test --events-jsonl EVENTS
```

Pass the events and a provenance JSON recording the pinned revision, lockfile and
`Dockerfile.test` hashes, container image digest, toolchain and environment to
`python3 -I scripts/zxsh-inventory.py --xsht ... --linux-events EVENTS --reference-provenance PROVENANCE.json`.
Linux native receipts require that provenance and the `xsh-test-helper` hash;
reference hashes remain strictly checked against the recorded values.

After reviewing the full outcome diff and pushing the receipt, publish the
exact verified artifacts from that run. Recompute the tag from the new
receipt. Never replace assets under an existing tag.

```sh
tag="zxsh-reference-$(sha256sum "$inventory/reference.json" | cut -d' ' -f1)"
bin="$oracle/target/x86_64-unknown-linux-musl/verification"
gh release create "$tag" --target "$(git rev-parse HEAD)" --prerelease --latest=false \
  --title "ZXSH Linux x86-64 musl reference at $pin" --notes "Verification artifacts for XSH $pin" \
  "$bin/xsh" "$bin/xsht" "$bin/xsh-test-helper" "$inventory/reference.json" "$inventory/tests.tsv"
python3 -I scripts/zxsh-inventory.py --restore-linux-reference
```

Use a short checkout path on the workspace filesystem. Keep Docker's
default confinement. Reuse the running, prepared container; the launcher
runs as the calling UID, with the container's fixture tools and `PATH`, and
records its name in the receipts. Do not substitute host Python, OpenSSL
or util-linux. The launcher serializes parity processes in the same
checkout; don't overlap it with direct full-suite invocations. For a manual
phase, replace `python3 -I scripts/zxsh-parity.py` with
`sh scripts/zxsh-parity-gate.sh` and keep the runner arguments.
The parity and progress gates always build their candidate in ReleaseSafe.
For a standalone Linux qualification phase, build the same artifacts with
`./zig build zxsh-build -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe -Dzxsh-native-tests=true --prefix .work/tmp/zxsh-build`.
Unit tests still default to Debug.

For a lane install, run these commands from the repository root. The install
enables the same account-file fixtures as the parity and progress gates.
These gates build `zxsh`, `zxsht`, and `xsh-test-helper` together.
Native tests find the helper beside the interpreter. Keep the
cache, target and optimization options the same across commands.

```sh
./zig build zxsh-build -Doptimize=ReleaseSafe -Dzxsh-native-tests=true --prefix .work/tmp/zxsh-build
python3 -I scripts/zxsh-parity.py --candidate .work/tmp/zxsh-build/bin/zxsh
./zig build zxsh-progress
```

Ordinary installs default to production account paths. The lane flag enables
`applet.test_host()` and permits `XSH_PASSWD_FILE`, `XSH_GROUP_FILE`, and
`XSH_SHADOW_FILE` fixture paths for the account applets.

Linux native parity stages under a short directory in the main checkout's
`.work/`. An explicit `--run-root` must also be inside that checkout, on the
same filesystem, and short enough for the Unix socket fixtures. Other parity
modes can use `--run-root "$TMPDIR"` for isolated staging.

Run the app suite with `(cd apps/zxsh && ../../zig build test --summary all)`.
The macOS arm64 profile measured about one minute of test execution.

`./zig build zxsh-progress` checks native passes and per-file gaps against
`apps/zxsh/compat/progress/`; `zxsh-parity` runs it too. Record progress with
`python3 -I scripts/zxsh-parity.py --native apps/zxsh/zig-out/bin/zxsht
--update-baseline` and the same with `--frontier`; `docs/roadmap.md`
"Progress ratchet" has the rules.

Run `./zig build zxsh-sweep -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe`
to measure every script and core check even when native compatibility fails.
For the sweep and each frontier run, compare the three candidate hashes
against a qualifying native receipt using the printed run IDs.

```sh
sh scripts/zxsh-parity-gate.sh --verify-artifacts "$native" "$other"
```

This checks binary identity only. Inspect each run's verdicts separately.
The sweep leaves both ratchets unchanged. The full parity gate still
requires the paired selection and both progress checks before the sweep.

Run `./zig build zxsh-frontier -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe`
twice on the same clean revision to verify the generated frontier independently
of native compatibility. Require both comparisons to pass, both receipts to
qualify and all three binary hashes to match the native runs. A directly
supplied runner produces exploratory evidence only.

In a frontier receipt, `generic_failure_counts` breaks down files labelled
`test: FAIL without a diagnostic` by the number of failed cases of each
kind. The runner can print several statuses before the matching diagnostic
blocks. A single file label can therefore cover several kinds of failure.
Look up the exact ID in `cases` and read its `failure_kind` and retained
`evidence` directory. The frontier requests a typed `reason.failure_kind`
on the candidate's terminal test events and matches them by exact ID.
`test.expect-status` records a status mismatch even if the nested script
printed an unsupported diagnostic. `nested-refusal` records the runner's
refusal of a nested invocation. The runner can also reach that outcome
from a child exiting with status 2 and printing an unsupported diagnostic.
Missing or unknown event data stays `unclassified`. These annotations
describe the observed failure without changing verdicts, gap counts or
protected IDs.

Source-only integration may use the independently reviewed [scoped native
admission](zxsh-source-integration-proposal.md). That admission never replaces
full release or ratchet qualification. For unclassified changes, use the
full procedure below.

For a strict qualification batch, activate the [Buildlib environment](#buildlib-fleet-checks)
and prepare the [Repomod fixture](#repomod-fleet-checks). Run the full gate
twice in the same clean Linux checkout and fixture. Keep the build cache intact.

```sh
./zig build zxsh-qualify -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe \
  -Dzxsh-source-revision="$(git rev-parse HEAD)" \
  -Dzxsh-buildlib="$BUILDLIB_REPO" -Dzxsh-repomod="$STUFF_REPO" \
  -Dzxsh-repomod-tools="$REPOMOD_TOOLS"
```

The `zxsh-qualify` step requires all three checkout and fixture options before
running `zxsh-parity` with both fleet gates. Check each result independently.
For cold CLI samples and child lifecycle checks,
use the [experimental comparison](zxsh-fleet.md). Rust remains the default.

To protect new Linux matches while compatibility still fails, follow the
promotion procedure below.
Use the two native run IDs printed by the gate, oldest first, without
the `.json` extension.

```sh
sh scripts/zxsh-parity-gate.sh --promote-native "$first" "$second"
```

Use only trusted local receipts from these builds. They are unsigned. The
command verifies the retained reference, source revision, fixture, inventory,
counts and every test verdict. It rehashes all three candidate binaries beside
one another in the build cache. Both receipts must record the same `sha256`
for `zxsht`, `zxsh_sha256` for `zxsh` and `xsh_test_helper_sha256` for
`xsh-test-helper`. Older receipts without those fields cannot promote.
For the first promotion at an approved new Linux pin, both runs must report
`uninitialized`. The command requires a strict gain over the union of all
previous Linux matches still present in the new inventory. Review the printed
retired IDs against upstream changes. Historical files remain intact. Use this
two-run procedure for a pin transition. Subsequent promotions write only a strict
superset of the current Linux `passing.txt`. The command prints both receipt
hashes for the commit. It cannot drop IDs, update the frontier or qualify a release.

**Hosts that lack a kernel feature.** Some native cases need IPv6 sockets,
`/proc/modules` or util-linux `mountpoint --show`. Docker's default seccomp
profile can block the last one. Two `cksum --debug` cases can't run on a CPU
that has AVX-512 but not VPCLMULQDQ. The native gate checks for each feature. Where
one is missing, it reports the listed cases as `needs_environment` if both
tools stop at the recorded message in the same run. They are not measured
there and do not count as matches. Protected IDs among them stay in the
baseline, and neither an update nor a promotion can gain one. For those
protected IDs the frontier adds no failure label to the file and names them in
the receipt. An unprotected case keeps its label.
Any other failure still counts, and a host with the feature runs every case.
The release record names the cases left out.

### Repomod fleet checks

Set `STUFF_REPO` to a checkout containing the pinned commit below and
`REPOMOD_TOOLS` to the directory containing `ruff`, `ast-grep`,
`workflow-lint` and the prepared `cache/`. The fixture container must
see the tools, workspace and build cache at the same absolute paths as
the host. Use the Linux fixture configured for `zxsh-parity` and run

```sh
./zig build zxsh-repomod -Dtarget=x86_64-linux-musl \
  -Dzxsh-repomod="$STUFF_REPO" -Dzxsh-repomod-tools="$REPOMOD_TOOLS"
```

Use `zxsh-qualify` for strict qualification. Focused `zxsh-parity` runs can also include
Repomod alongside any selected Buildlib check. Selecting either Repomod
option requires the other.
This opt-in check uses the ReleaseSafe parity binaries and leaves the
production Rust runtime unchanged. Each run exports the full pinned
tree into a new directory and removes the export on exit. The printed
`.work/tmp/zxsh-repomod.*` directory retains the Stuff revision, binary
hashes, runner status, stdout, stderr and `events.jsonl` for inspection.
The host needs Git, tar, jaq and sha256sum.

To compare against Rust or reproduce the checks manually, follow these steps.
Use Stuff `3bc0b34cddd332c4b0ceaaaa334e0fff2b743068` and the retained
Linux reference at `6aa5a740`. Export the complete Stuff tree with
`git archive` into separate workspace scratch directories for Rust and Zig.
Include Ruff, ast-grep 0.51.3 and workflow-lint on the fixture PATH.
Set `SYNC_XSH_CACHE` to the prepared tools cache. Run from each export root
as the unprivileged fixture user with `HOME=/home/compat` and `LC_ALL=C`.

The reference passed all 1,396 IDs. The gate verifies the schema-1 event
sequence, worker count, run identity, case outcomes and final counts. It
checks the digest of the sorted, newline-terminated IDs against the full
reference selection. Give each invocation a fresh absolute path for
`events` outside the export. In each export set `runner` to the absolute
path of the retained `xsht` or ReleaseSafe `zxsht`. Capture the status
even when the runner fails.

```sh
status=0
"$runner" test -j 2 --events-jsonl "$events" xsh/repomod/ || status=$?
```

From the repository root, pass the actual status and event file to the
gate on a host with jaq and sha256sum. Exercise the negative controls
with the successful reference log.

```sh
sh scripts/zxsh-repomod.sh "$status" <"$events"
sh scripts/test-zxsh-repomod.sh "$reference_events"
```

For a failed run, compare finished IDs to the reference and report
passes, failures, skips, timeouts and unscored IDs separately. Count
file-level failures outside the ID totals. A truncated run cannot
establish coverage.

### Buildlib fleet checks

Use the exact Buildlib `27b1edeac487e88a971552f7f458ea6c3d38c63a`
checkout and put `jaq` on PATH. Give the candidate the BPOZ source revision so Buildlib's
`stage-xsh-release` can validate its version without a production fallback.

```sh
./zig build zxsh-buildlib -Dtarget=x86_64-linux-musl \
  -Dzxsh-source-revision="$(git rev-parse HEAD)" -Dzxsh-buildlib="$BUILDLIB_REPO"
```

Pass both options to `zxsh-parity` or `zxsh-qualify` to include this
workload with the same ReleaseSafe binaries. The gate uses Buildlib's
pinned static Rust product and its unchanged native `compare_zxsh.xsh`.
It requires all 579 cases and 10 commands to match and every exception for
the old experimental build to be diagnosed as stale. It does not edit
the exception list, update the consumer pin, or accept any new difference.
The legacy Python-backed gate is historical evidence, not acceptance for
this Buildlib revision.

### Historical Z4 replay

To replay the 14-file Z4 closing set on Linux, use the XSH verification
build at `2c92eebef38921a7177569b86d12e3c5a4bd7936` and a matching BPOZ build.
The HTTPS fixtures launch bare `python3.15` for both the server and its
readiness probe. The runner resolves that name from the invoking `PATH`
and resolves `python3` from the interpreter running the runner. Put only
`python3.15` in a fixture-specific PATH directory so the runner can keep
its usual Python.

For Linux x86-64 musl, the
[Buildlib lock](https://github.com/laputa-systems/buildlib/blob/835c3b27a3318111f8374c7f97c72da7b6d79762/bootstrap/python.lock)
selects `cpython-3.15.1-x86_64-unknown-linux-musl.tar.xz` from release
`6f7c0d46e2eda7f66c705022f1950034045f74d0`. Set `ASSET` to the downloaded
file and verify it before extracting it into scratch.

```sh
test "$(wc -c < "$ASSET")" -eq 9313868 &&
  printf '%s  %s\n' \
    9cb15d2b4f1d984063a0102e69e84cec29ee00007e801a4c04e57d144e9e03a2 \
    "$ASSET" | sha256sum -c -
```

If the default musl loader is absent, use an available local musl loader
with the extracted scratch copy. The Linux run used `patchelf --set-interpreter`
on that copy. Run `python3.15 -I -c 'import ssl; print(ssl.OPENSSL_VERSION); assert ssl.OPENSSL_VERSION.startswith("Rustls ")'`
with the fixture PATH. For a readiness check, start the pinned XSH
`core/tests/fixtures/http-tls/server.py` with `python3.15` and a scratch
port-file argument. Once it publishes the port, run the same script with
`probe "https://127.0.0.1:PORT/"` and then stop the peer. The probe checks
the fixture CA, HTTP 200 and the exact response body.

Set `XSH_REPO` to the oracle checkout, `PINNED_XSH` to its verification
binary with `xsht` beside it, `ZXSHT` to the existing BPOZ build's test
binary, and `RUSTLS_PYTHON` to the absolute path of the verified fixture
interpreter. Run from the BPOZ checkout.

```sh
(
  set -eu
  export XSH_REPO
  mkdir -p .work/tmp
  fixture_bin=$(mktemp -d .work/tmp/z4-python.XXXXXX)
  ln -s "$RUSTLS_PYTHON" "$fixture_bin/python3.15"
  export PATH="$PWD/$fixture_bin:$PATH"
  set --
  while IFS= read -r file; do
    case "$file" in ''|\#*) continue ;; esac
    set -- "$@" --native-only "$file"
  done < apps/zxsh/compat/progress/Z4.closing.txt
  python3 -I scripts/zxsh-parity.py --native "$ZXSHT" \
    --reference "$PINNED_XSH" "$@"
)
```

On Linux x86-64 at BPOZ `ed4fc3d0`, this filtered run matched 161 of 161
recorded outcomes, with zero skips or differences. It exited 1 because
the global ratchet reported 161 newly matching IDs. Use the per-ID receipt
under `.work/tmp/zxsh-parity/receipts/` to separate those results from the
ratchet status. A separate Linux x86-64 run at the same revisions matched
all 55 current composed witnesses with exit 0, including the expected SSH
host-key refusals and HTTP/2 over TLS. The SSH fixture needed `nc`; the run
used a checksum-verified package extracted in scratch, with all peers bound
to loopback. Neither run qualifies native macOS or updates the ratchets.

The exporter copies each package's complete production inputs, including
`compress`'s `donor/aegis` source tree and donor license, so the milestone gates
build unmodified exports without copying anything from the committed snapshot.
Their workspaces omit the test-only `testingx` and `shakedown` packages, and
both the fresh and relocated runs deny original-checkout and source-snapshot
reads.

BPOZ-80 update: the M4 consumer now drives a client-initiated rekey against the
gate's pinned OpenSSH peer while a command channel stays busy, and keeps the
in-process `SshzServer` rekey only as supplementary both-directions coverage.
The strict-KEX markers are required at the first exchange and ignored on later
exchanges, so the independent peer's marker-free rekey proposal is accepted.
`./zig build --build-file libs/ssh/build.zig test-rekey-peers` drives both
client- and peer-initiated rekeys against pinned OpenSSH and Dropbear peers,
with a same-source Dropbear build lowering its compile-time 1 GiB rekey
threshold for the peer-initiated case. The Debug stack overflow in the key
parser is resolved by per-algorithm validation frames;
`./zig build --build-file libs/ssh/build.zig test-key-parser-safety` runs that
parser suite in Debug and ReleaseSafe, and the M4 consumer also runs in both
modes.

Before the first full `test-unit` run from a fresh checkout, run
`./scripts/fetch-rustls-python.sh` to provision the locked Rustls Python 3.15
peer. The tests resolve the cached launcher; set `TLS_INTEROP_PYTHON` to an
explicit Rustls Python executable only when needed. Linux
container qualification uses the same owned Python already baked into the
architecture-specific qualification image. The M3 downloader
uses the same interpreter. OpenSSL reference tests require an executable that
supports the tested TLS 1.3 suites and groups, plus the development libraries
located by `pkg-config`. The ML-DSA-65 interop tests report a skip when the
OpenSSL peer does not advertise the TLS signature scheme.

`test-unit -Dmodule=csv` also replays the recorded `tests/xsh-contract/csv`
cases against `libs/csv`'s streaming API.

`test-unit -Dmodule=cpio` runs the newc and CRC-newc reader and writer tests,
including short-read streams, corrupted CRC payloads, malformed and truncated
headers, and a replay of the recorded `tests/xsh-contract/cpio` cases. Those
cases were recorded from XSH `88c37ad` with `scripts/xsh-oracle.sh`; check them
with `./scripts/xsh-oracle.sh check tests/xsh-contract/cpio/*`.

`test-unit -Dmodule=extract` runs verified extraction against a private stage:
entry, output, entry-output and index budget refusals, cancellation at
checkpoints, a `shakedown.everyFault` sweep over staging and publication, and
a replay of the recorded `tests/xsh-contract/extract` cases. Those cases were
recorded from XSH `88c37ad`; check them with
`./scripts/xsh-oracle.sh check tests/xsh-contract/extract/*`.

`test-unit -Dmodule=ini` runs the donor parser tests, the configured line-limit
tests (including an over-limit line error) and the recorded
`tests/xsh-contract/ini` cases against `libs/ini`'s XSH value policy.

`test-unit -Dmodule=trust` replays the recorded `tests/xsh-contract/trust`
cases through strict root-bundle loading and exercises the SPKI block policy,
Linux root selection and the root-change admission rule. Its deterministic
case holds an admitted transfer across a root-file change: the next admission
fails while the transfer that was already admitted completes. On macOS it
also evaluates a local three-certificate hierarchy through dynamically loaded
`SecTrust`, proving scoped anchors, hostname policy, SPKI blocking of peer
certificates only, and that an abandoned verification job is reaped after a
late executor run. `--build-file libs/trust/build.zig test-sanitizer` reruns
those macOS and job tests with ThreadSanitizer; on a host without that
sanitizer the step reports a compile error rather than skipping.

`./scripts/verify-ssh-peers.sh` is the SSH interoperability lane.
Set `XSH` to the pinned Fleet runtime when it is not on PATH; both peer
drivers use it to generate and check the disposable Dropbear host key. It builds two
Docker images from pinned sources — OpenSSH 10.2p1 with LibreSSL 4.2.3 and
Alpine 3.23 with `dropbear=2025.88-r1` — mounts generated Ed25519 fixtures, starts one server
of each kind on a loopback port, and drives the exported `ssh` module over real
TCP sockets with `tests/peers/ssh/src/main.zig`. A third fixture served by the
same binary sends a KEXINIT whose kex name-list contains an empty element; the
client must reject it with `AlgorithmNegotiationFailed` before authentication.
The lane records strict handshake, host-key accept/reject, exec, cancellation
and malformed-peer outcomes with explicit pass and skip counts in
`.work/tmp/ssh-peers/results.json`; a skipped scenario is never counted as a
pass. Dropbear ignores `signal` channel requests, so its cancellation case
records a skip after the client sends one TERM and closes the channel on a
bounded local budget, while OpenSSH proves the terminal exit-signal path.
`verify` runs this lane as the named `ssh-peers` lane and records its counts
alongside the build lanes. The lane needs a reachable Docker daemon; an absent
daemon is reported as unavailable and fails the lane rather than skipping it.

## Verified on this host

macOS arm64 (Darwin 27.2.0), Zig 0.17.1 from the bundled `zig-aarch64-macos` archive:

- `./zig version` → `0.17.1`; `./zig env` reports `zig_exe` and `lib_dir` under `.work/toolchain/`.
- `./zig build graph` → 29 catalog rows with dependency edges.
- Registering `posix-regex` extends the graph to 30 rows; its C sources compile without a libc link.
- `./zig build check` → pass.
- `./zig build test-unit` → pass (all registered library, tool and vendor test roots).
- `./zig build test-component` → one cross-module test.
- `./zig build test-integration` and `test-e2e` include both root tests and
  HTTP protocol tests.
- `./zig build lint` → pass with the curated rule baseline; `lint-proof` → pass.
- `./zig build docs` → four `api.json` files installed under `zig-out/docs/`.
- HTTP corpus replay passed 600 tests with `./zig build fuzz -Dmodule=http --summary all`.
- `./zig build export-check` → external consumer compiled; 555 files, 11980 KiB acquired closure.
- `./zig build export-check` after the production-input export fix → external consumer compiled; 561 files, 12052 KiB acquired closure.
- `./zig build offline-check` → pass in fresh and relocated checkouts; no sentinel call.

## HTTP fuzz evidence

| Lane | Command | Requested mutation budget | Result on macOS arm64 |
| --- | --- | --- | --- |
| Corpus replay | `./zig build fuzz -Dmodule=http --summary all` | None | 600 tests passed |
| Mutation, before the lane below | `./zig build fuzz -Dmodule=http -Doptimize=ReleaseSafe --fuzz=10K --summary all` | 10,000 iterations | Corpus passed. Mutation found an HTTP/3 frame model mismatch (expected 54, found 42). The build summary still printed success. |

The mutation failure was the frame model, not the parser: `parse` permits
bytes after one frame and the model required the frame to end the input. The
model now accepts trailing input, and unit tests pin trailing bytes after DATA
and after an extension frame.

## Mutation fuzzing

`./zig build fuzz -Dmodule=<package>` runs the package's tests over their seed
inputs. Add `-Dfuzz-runs=N` to mutate each fuzz target for N inputs too:

```sh
./zig build fuzz -Dmodule=http -Doptimize=ReleaseSafe -Dfuzz-runs=10K
```

The lane (`build/fuzz_lane.zig`) runs each target in its own process and exits
nonzero when one returns an error, crashes, finishes no input for 60 seconds,
cannot start, or ends before it has run N inputs. It goes on to the remaining
targets, names each failed one, and ends with how many targets passed and how
many inputs ran. A failing input is saved to
`.work/fuzz/<package>/<target>-<digest>`; its bytes are what the target's
`.corpus` takes, so a regression test can embed the file as it is. Keep that
file: Zig's fuzzer does not repeat a run exactly, even with the same seed.

| Option | Meaning | Default |
| --- | --- | --- |
| `-Dfuzz-runs=N` | Inputs per target, with an optional K, M or G | seeds only |
| `-Dfuzz-seed=N` | Seed of the mutations | 0 |
| `-Dfuzz-target=TEXT` | Only the tests and targets whose name contains TEXT | all |
| `-Dfuzz-hang-seconds=N` | Longest wait for one input to finish | 60 |

Do not use the compiler's own `--fuzz=N`. In the pinned Zig 0.17.1 it exits 0
after a target fails, because the build runner counts results before it fuzzes
(ziglang/zig#37167, laputa-systems/zig-build#13). It also waits forever for a
hung target. The `fuzz` step gives it no tests to mutate, so there it stops with
`no fuzz tests found` and exit status 1. Other steps, and package `build.zig`
files run on their own, still have the defect.

`./zig build test-fuzz-lane` runs the lane over targets that fail, crash, hang
or never start on purpose (`tests/fuzz_lane.zig`) and requires each to be
reported. `test-component` includes it. `tools/fuzz` keeps its own lane, below.

## XSH behavior oracle

`./scripts/xsh-oracle.sh [record|check] [CASE_DIR ...]` builds Rust XSH at the
roadmap's pinned baseline in a disposable worktree under `.work/tmp`, runs each
case's `probe.xsh` against its committed `inputs/`, and records stdout, stderr,
exit status and each listed filesystem effect as hexadecimal bytes in
`expected.zon`. The default `check` mode reruns the probes and requires the
committed files to match byte for byte; `record` rewrites them. `CASE_DIR` is a
`tests/xsh-contract/<lib>/<case>` path; with no argument all cases run. The
`tests/xsh-contract/contract.zig` loader reads these cases. The
`./zig build test-xsh-contract` lane checks the committed qualification registry,
names every case's origin, records aggregate coverage and keeps the digest and
compress vector checks as fixture validation; it is not a pilot for behavior
execution. `docs/qualification.md` maps each required case to its
implementation-driving runner. With no `CASE_DIR`, the oracle uses every case in
`tests/xsh-contract/registry.tsv`, including nested cases, and checks each
origin against its `case.zon`.
The `posix-regex` cases under `tests/xsh-contract/posix-regex/` are also
replayed by `./zig build test-unit -Dmodule=posix-regex`, including the
leftmost-longest versus leftmost-first capture divergence case.
The `rootfs` cases under `tests/xsh-contract/rootfs` are additionally replayed
against the confined implementation by `./zig build test-unit -Dmodule=rootfs`.
The `extract` cases under `tests/xsh-contract/extract` are replayed against
the staged implementation by `./zig build test-unit -Dmodule=extract`, after
their observations are checked with `./scripts/xsh-oracle.sh check`.
The `ssh` cases under `tests/xsh-contract/ssh` are replayed by the same unit
lane: they record explicit identity-option admission, path types, and agent
fingerprint parsing at XSH `88c37ad`, while the agent socket and key-file
permission cases run against real fixtures in `test/agent_auth_test.zig`.
The `exec-certainty-*`, `session-opaque-handle` and `exec-command-string-not-argv`
cases port the certainty wire spelling, session capability and command-string
observations from `tests/xsh/ssh-connect.xsh`, `ssh-session.xsh` and
`ssh-exec.xsh`; the same unit lane checks the Zig submission, poisoning and
capture-bound semantics against them.
The `known_hosts` cases also replay recorded entry admission, the required
trust choice and explicit fingerprint spelling through `libs/ssh`'s strict
trust module; wildcard, negation, port and revocation decisions are ported
from XSH's `known_hosts.rs` tests and run in the same unit lane.

The `patch` cases under `tests/xsh-contract/patch` are replayed by
`./zig build test-unit -Dmodule=patch`. Their probes record a unified diff,
git rename and mode headers, a rejected hunk that leaves its target unchanged,
and a symlink ancestor that cannot write outside the root at XSH `88c37ad`.
The same lane replays the git 2.55 and GNU patch 2.8 reference corpora brought
in with `pedronaugusto/parallax`.

The `dirs` cases under `tests/xsh-contract/dirs` are replayed by
`./zig build test-unit -Dmodule=dirs`. Their probes launch a child XSH through
`applet.current_exe()` under an explicit process environment, because the
`directories` crate reads the process environment rather than XSH's scoped
environment overlay; this makes unset, empty and relative values observable.

`tests/xsh-contract/negative-controls.sh` proves that a missing runner, a fake
not-run success, an unavailable required capability and a required case absent
from an otherwise passing module log make qualification fail, while legitimate
skips and real runner output pass. It also runs
`tests/xsh-contract/qualification-results-controls.sh`, which synthesizes a
complete evidence record from the registry and proves the validator rejects an
unsuccessful top-level exit, a failed required lane, a missing case, a missing
lane, an unsatisfied case and a zero-work test lane.
`BPOZ_QUALIFICATION_SEED=missing-runner VERIFY_EXECUTION=native ./zig build verify`
seeds a required case with no runner into the aggregate and must fail.
`tests/xsh-contract/qualification-results.sh <results.json>` checks retained
evidence against the exact `HEAD`, compiler identity, execution attestation,
the exact registry case set, the exact required lane set and executed test
counts. The manually dispatched `.github/workflows/qualification-macos.yml`
runs the required lanes, retains the results and logs as an artifact, and
records environment-limited verify lanes without claiming platform or
production qualification.

The `sys` cases under `tests/xsh-contract/sys` are replayed by
`./zig build test-unit -Dmodule=sys` and `./zig build test-xsh-contract`;
Linux-only cases report not-run on other hosts. The five cases whose probes
record a fixed `not-run: Linux-only observation normalized` marker are
fixture-only in `docs/qualification.md`, not behavior evidence. Privileged Linux
cases run in `./zig build --build-file libs/sys/build.zig test-privileged`, which
prints `not-run` when the host is not Linux or lacks the required capability; a
not-run outcome is never counted as executed work.
`./zig build test-unit -Dmodule=sys` also runs `libs/sys/tests/netlink_test.zig`:
its socketpair fixtures prove aligned multi-message decoding, collection past
the first datagram through NLMSG_DONE, sequence and peer validation, truncation,
receive deadlines, generic-netlink header skipping and permission-error
classification. `collect` takes an explicit completion policy — `.single` for
one reply datagram, `.acknowledgment` for a successful `NLMSG_ERROR` or
`NLMSG_DONE`, `.multipart` for `NLMSG_DONE` — and returns `error.Incomplete`
when the datagram budget is exhausted before that condition is met. Regressions
cover a reply before a later ACK, a dump split across datagrams, and exhaustion
before completion. Its read-only `nlctrl` and `RTM_GETLINK` probes report an
explicit not-run on non-Linux hosts or when the kernel denies access. The same
unit lane compiles `libs/sys/tests/consumer_check.zig` as an external consumer
of `sys`; `./zig build check` additionally compiles it for `x86_64-linux` and
`aarch64-linux` so lazy analysis cannot hide an uncompilable public entry point.

The `datetime` cases under `tests/xsh-contract/datetime` are replayed by
`./zig build test-unit -Dmodule=datetime`. They cover UTC calendar round trips
and bounded formats, host `TZ` DST behavior in a child XSH, C/POSIX locale
metadata, and platform long-double parse and format observations. The DST gap
probe normalizes either host resolution to one token; the long-double probe
avoids precision-dependent output, and the target-specific facts are asserted
in `libs/datetime/tests/platform_tests.zig`.

The `walk` cases under `tests/xsh-contract/walk` are replayed against the
descriptor-backed walker and glob engine by
`./zig build test-unit -Dmodule=walk`. That lane also runs the 78-pattern
Git differential corpus ported from zlob and the raw-byte API checks.
Use `./scripts/xsh-oracle.sh check tests/xsh-contract/walk` to verify only
those four recordings; the unfiltered oracle also visits pre-existing cases.
The nested `tests/xsh-contract/walk/linux-fixture/non-utf8-byte-name` case is recorded
from the Linux Alpine lane with genuinely ill-formed UTF-8 filenames; its
replay runs on Linux and skips loudly on macOS. On Linux, create the names
from `inputs/names.hex` before `xsh-oracle.sh check`; the walk unit lane
creates them itself.

The byte-exact invalid-UTF-8 case in `libs/walk/test/test_walk.zig` keeps its
fixture on a native Linux filesystem (`/tmp/zlob-walk`) because a checkout
bind-mounted from a host filesystem rewrites ill-formed name bytes to U+FFFD;
that rewrite made the case dereference a null lookup. The case and all of its
assertions remain in the walk unit lane on Linux and macOS.

The `rootfs` unit lane runs `libs/rootfs/tests/root_test.zig` (symlink
planting and a concurrent swap race), `publication_test.zig` (a shakedown
`everyFault` sweep over zio's `std.Io`) and `xsh_contract.zig`. The sweep
reports the seeded sites it injected at create, write, sync and rename; a
fault at any site leaves the destination holding either the old or the new
bytes.

`metadata_test.zig` is a fourth root in the same lane. It renames a file
after opening its descriptor and checks that xattr operations still address
the checked inode, replays the fs_xattr strict-mode, symlink-follow and
invalid-input observations, reads back a Linux POSIX ACL fixture, and copies
a sparse file between descriptors. The Linux ACL readback case requires a
filesystem with POSIX ACL support: set `BPOZ_ACL_DIR` to a writable directory
on such a filesystem (a container tmpfs works) to run its fixture assertion;
without it the case reports no assertion. The five xattr and metadata cases
under `tests/xsh-contract/rootfs` are recorded by `scripts/xsh-oracle.sh` from
XSH `88c37ad` and replayed by `xsh_contract.zig`; `scripts/xsh-oracle.sh check`
verifies their committed observations.

The seven `transfer-*` cases under `tests/xsh-contract/rootfs` port the XSH
`tests/fs_transfer` copy, tree, publication, preservation, interruption and
policy suites. They are recorded from XSH `88c37ad` with
`./scripts/xsh-oracle.sh check tests/xsh-contract/rootfs/transfer-*` and
replayed by the same rootfs unit lane, which also sweeps every staging and
journal fault site and checks recovery after each one.

The process cases under `tests/xsh-contract/process/` are recorded from the
same baseline and replayed by `./zig build test-unit -Dmodule=process`.
`process` has dependency edges to `zio` and `testingx`.

`test-unit -Dmodule=net` replays the recorded `tests/xsh-contract/net` cases
against the bounded runtime: scheme and pool admission are refused before DNS
and the deadline is expressed in milliseconds. The same lane runs the ported
zurl read-bound tests and the phase deadlines, bounds, cancellation, cleanup
counter and loopback TCP cases. It also drives 1000 sequential operations with
`max_active=1` and `max_pending=0`, retiring each handle, and prints the
retained-operation count before and after; storage must track live or
retired-but-undrained ownership rather than the operation count. Check the
committed observations with
`./scripts/xsh-oracle.sh check tests/xsh-contract/net/*`. `net` has dependency
edges to `zio` and `testingx`.

The four `tests/xsh-contract/net/dns-*` cases port the XSH baseline `dns.xsh`
tests. They cover mocked AAAA lookup arguments, invalid arguments, explicit
UDP queries against a server, and the host resolver. The explicit-server case
needs the fixture under `tests/xsh-contract/net/dns-explicit-server/inputs/`;
start it before the oracle runs and point the probe at it:

```
python3 tests/xsh-contract/net/dns-explicit-server/inputs/dns_fixture.py --port 15353 &
XSH_DNS_TEST_SERVER=127.0.0.1:15353 ./scripts/xsh-oracle.sh check tests/xsh-contract/net/dns-*
```

The fixture answers `fixture.test` with direct A and AAAA records, `cname.test`
with a two-hop CNAME chain ending in an A record, and `truncated.test` with
the TC bit set. The Zig replay uses an in-process loopback UDP server with the
same response shapes, so `./zig build test-unit -Dmodule=net` needs no fixture
process.

## External conformance drivers

`./scripts/conformance-drivers.sh` is the conformance lane. It builds the
ported judge, the ported expect library and the Zig consumers from
`tools/conformance/build.zig`, builds the pinned sideeye snapshot from
`tools/conformance/sideeye/build.zig`, and locates or builds Rust XSH at the
roadmap baseline (`XSH_BIN` or `XSH_REPO` can override discovery). It then runs
one atomic-write scenario and one seeded-fault variant against both XSH and the
Zig consumer, captures every crash world independently of sideeye's own judge,
and applies `conformance-judge` (L0, L1 and the added mode-bits checker) to each
world. The PTY cases run against both implementations through `pty-cases`, with
identical patterns, input and whole-call deadlines. A nonzero pass count and the
rejection of both broken consumers are required; the script exits nonzero if a
lane is missing or disagrees.

`./zig build --build-file tools/conformance/build.zig conformance` runs the
ported judge and expect tests and installs `conformance-judge`, `pty-consumer`,
`atomic-consumer` and `pty-cases` under the chosen `--prefix`. The scenarios and
their recorded observations live under `tests/conformance/cases/`; see
`tools/conformance/README.md` for the limits of the port and of the oracle.
On macOS the lane uses sideeye's `--no-oracle --allow-unverified` mode because
`fs_usage` needs privileges the lane does not assume; that limitation is
printed in every sideeye report the lane records.

`test-unit -Dmodule=compress` also exercises `compress.bzip2`: levels 1–9,
concatenated streams, decoded reference streams written by the system `bzip2`,
malformed and truncated input, short and failing reads, output failure and
allocation failure. It replays the nested `tests/xsh-contract/compress/concat/bzip2-cases`
cases, which `./scripts/xsh-oracle.sh check` verifies against XSH `88c37ad`.
`./zig build --build-file libs/compress/build.zig bzip2-oracle-check` builds the
`bzip2-oracle` harness and cross-checks both directions against the `bzip2` CLI
and Python `bz2`, including concatenated streams and corruption refusals.

`test-unit -Dmodule=net` also runs the runtime and TCP pipeline on Marionette's
simulated network: 300 seeds with lost and delayed packets, early hang-ups and a
closed port, then the same checks against a copy with a planted leak.
`test-unit -Dmodule=testingx` checks our patch to the simulator and its known
limits. The simulator's own suites are opt-in, because an optimized build of
them takes minutes:

```sh
./zig build --build-file libs/testingx/build.zig test-marionette
./zig build --build-file libs/testingx/build.zig test-marionette -Doptimize=ReleaseSafe
```

`libs/testingx/marionette/README.md` says how to use it and where it can fail
correct code.

## Differential codec fuzz lane

`./zig build fuzz -Dmodule=fuzz` runs the imported differential lane from
`tools/fuzz`. `scripts/differential.py` builds a deterministic seed corpus for
gzip, zstd, xz, lzma and bzip2 from CPython's codecs plus the imported
`inputs/xz` and `inputs/zstandard` fixtures, mutates it for a bounded number of
rounds (default 160, override with `-Drounds=N`), and decodes every case twice:
once through the independent reference in CPython and once through
`libs/compress` via `decode-harness`. Both sides must accept or reject the same
input and, when accepted, produce identical bytes. Bytes after the first
complete stream are trimmed by the reference before either side decodes. A
disagreement is delta-debugged to a small reproducer, written with both
outcomes to `.work/tmp/fuzz/differential-report.json`, and fails the lane.
`--seed` (`-Dseed=`) pins the campaign.

`./zig build test-unit -Dmodule=fuzz` runs the harness unit test, the imported
donor corpus replay and the planted-defect proof. The corpus replay checks
`deflate-puff` over the 27 imported DEFLATE fixtures and `zstd-compare` over
338 imported zstd fixtures, reporting pass, fail and skip counts separately.
The planted-defect proof first requires a clean campaign to agree, then injects
a one-byte decoder defect for zstd and gzip and requires the driver to report
and minimize a reproducing disagreement for each.

## Native crypto qualification

The qualification lanes drive the production native primitives through
`libs/tls/src/qualification.zig` and compare them with an imported Rust oracle.
`tools/qualification/convert_vectors.py` converts the committed Wycheproof and
CAVP files under `tests/qualification/vectors/` into the line protocol. Each
lane writes its results under `.work/tmp/qualification/`. `qualification-vectors`
reports pass, fail and skip counts; `qualification-differential` requires exact
agreement on every record and fails on any disagreement. The timing lane runs a
dudect-style fixed-versus-random secret test and fails when `|t| > 10`. The
benchmark and handshake lanes should be run with `QUALIFY_OPTIMIZE=ReleaseFast`;
their default Debug build is for smoke testing only. The graviola oracle is
built with `cargo` into `.work/tmp/qualification/cargo-target`, never into the
donor snapshot. Measured results and their limits are in
`libs/tls/QUALIFICATION_EVIDENCE.md`.

## Auxiliary checks

`./scripts/aux-check.sh --allow-fetch <lane>` fetches and hash-checks the
selected build root's pinned prerequisites, then runs that root's check.
These lanes can require network access and run outside the offline gate.

| Lane | What it checks |
| --- | --- |
| `compress-competitors` | Materializes the five pinned competitor source trees. |
| `encoding-bench`, `utf-bench` | Builds the standalone benchmark executables. |
| `encoding-comptime` | Tests the standalone decoder prototype in Debug and ReleaseSafe. |
| `tls-nonblocking`, `tls-std` | Runs the adapter tests with OpenSSL on PATH and the host crypto development libraries. |
| `tls-ktls` | Runs the kernel-backed adapter tests on Linux with kTLS support. |

## YAML suite lane

`./zig build --build-file libs/yaml/build.zig suite` fetches the pinned
yaml/yaml-test-suite data into `.work/tmp/yaml-suite` and runs the donor's
harness with `test/suite-skip.txt`. That skip list is empty: any check that
fails, or any listed check that starts passing, fails the lane. The lane is
separate from `test` so the offline unit gate needs no network.

## Native Linux qualification

`./scripts/gate-linux.sh M0|M1|M2|M3|M4` runs the committed-tree milestone gate
on a native Linux host with Linux isolation in place of macOS `sandbox-exec`.
The isolation lives in `tests/gates/linux/sandbox-exec`: it creates mount and
network namespaces, brings up loopback, denies reads of every source path named
in the macOS profile with tmpfs or an empty bind mount, and starts a local
OpenSSH peer for M4. Loopback TCP and `AF_UNIX` sockets stay available; external
networks have no route. `tests/gates/linux/docker` supplies the pinned Docker
subcommands gate.sh needs for that local peer. The gate itself, its success
lines, sentinel tools, fresh caches and relocation checks are unchanged.

`./scripts/gate-linux.sh isolation` builds `tests/gates/linux/src/main.zig` and
runs it with the isolation probe in fresh and relocated workspaces. The Zig
consumer checks that a child's nonzero exit is observed, original-source
reads fail, and an anonymous `AF_UNIX` socketpair really exchanges bytes,
observes peer EOF and closes both descriptors. Container qualification uses
the exact locked XSH `probe.xsh` inside the same sandbox, with guarded
loopback TCP and named `AF_UNIX` streams and external TCP refusal. Direct host invocation acquires exactly the same
locked XSH release through Buildlib before the existing sandbox, and uses
that absolute cache executable outside the denied checkout. No acquisition
or Python fallback runs in isolation. For offline direct-host operation,
preseed the existing checksum-verified Buildlib bootstrap and native runtime
(`BPOZ_BUILDLIB_BOOTSTRAP` and `BUILDLIB_XSH_RUNTIME_ASSET`) outside the
checkout; an unverified or inaccessible cache is a hard error.

Run the maintained helper/validator controls via the same pinned launcher:

```sh
scripts/qualification-xsh.sh --host-libc-test
scripts/qualification-xsh.sh tests/gates/linux/test_qualification_image.xsh
scripts/qualification-xsh.sh tests/gates/linux/test_check_record.xsh
scripts/qualification-xsh.sh tests/gates/linux/test_check_sharded_record.xsh
```

The last command runs the 53 generated fixture controls. To include the
six actual native artifact controls, pass the root containing both
`qualification-shards-amd64/` and `qualification-shards-arm64/` and their
exact source revision:

```sh
scripts/qualification-xsh.sh tests/gates/linux/test_check_sharded_record.xsh "$ARTIFACT_ROOT" "$REVISION"
EXPECTED_REVISION="$REVISION" scripts/qualification-xsh.sh tests/gates/linux/check_record.xsh "$RESULTS_DIR"
EXPECTED_REVISION="$REVISION" QUALIFICATION_ARCH=amd64 scripts/qualification-xsh.sh tests/gates/linux/check_sharded_record.xsh "$ARTIFACT_ROOT/qualification-shards-amd64"
EXPECTED_REVISION="$REVISION" QUALIFICATION_ARCH=arm64 scripts/qualification-xsh.sh tests/gates/linux/check_sharded_record.xsh "$ARTIFACT_ROOT/qualification-shards-arm64"
```

The qualification image helper likewise uses
`scripts/qualification-xsh.sh tests/gates/linux/qualification_image.xsh load|save`
with the existing `QUALIFICATION_IMAGE_TAR` and image environment from CI.
No legacy Python qualification helper is needed; the unrelated Python
TLS/drift fixtures remain unchanged.

`./scripts/gate-linux.sh offline` replays the committed tree's `check`, `stdx`
unit, component and graph lanes in fresh and relocated checkouts with isolated
source reads and independent caches. CI runs the two independent copies as the
`offline-checkout` and `offline-relocated` shards; the unsharded `offline`
profile remains the local and final-qualification lane.

`VERIFY_EXECUTION=native ./scripts/gate-linux.sh all` runs the required
profiles — `isolation`, `M0` through `M4`, `offline`, the contract registry lane
and the unit lane of every required contract module (including `sys` and its
live netlink cases), plus the component and HTTP corpus fuzz lanes — and retains
`zig-out/linux-qualification/results.json` with per-profile
status, native/emulated/cross-compiled classification, libc/ABI/kernel and
filesystem capabilities, and native/pass/fail/skip/unavailable counts. Logs are
under `zig-out/linux-qualification/logs/`. It exits nonzero when a required
profile fails or is unavailable. `VERIFY_EXECUTION=emulated` records every
profile unavailable without executing a lane, because Rosetta kills the
compiler; it never claims a pass.

Direct capability-bearing profiles have an explicit Linux x86-64/ARM64
native **host qualification envelope**, not permission to ship glibc fleet
products. The actual gate executable is one witness, together with available
dynamic native ELF system reporters at `/bin/sh`, `/usr/bin/env`, `/bin/env`,
`/usr/bin/getconf` and `/bin/getconf`. All recognized dynamic witnesses
must agree on the same resolved loader and libc family. A static shell or
standalone loader is not a libc identity and can qualify through the other
system witnesses. Musl reports the existing loader ABI marker `1`; on glibc
the inspected absolute native system `getconf GNU_LIBC_VERSION` must use
the same resolved loader. No arbitrary PATH reporter, Python interpreter,
or static XSH libc is used to infer host capability. Missing, unknown,
cross-target or conflicting native loader witnesses and nonempty
`LD_PRELOAD`, `LD_LIBRARY_PATH`, `LD_AUDIT` or
`LD_TRACE_LOADED_OBJECTS` are explicit unsupported direct-profile conditions:
use the separately admitted container qualifier instead, never silently
guess or fall back. Direct isolation-only still runs the original sandbox
contract without claiming libc capability. The immutable OCI profile's
separate identity admission and serialized `musl` / `1` are unchanged.

`VERIFY_EXECUTION=native ./scripts/gate-linux.sh profiles PROFILE...` runs a
selected subset and writes the same record shape. The offline profile has two
CI shards, `offline-checkout` and `offline-relocated`; the test profile has
three, `tests-compress`, `tests-system` and `tests-network`. Together the test
shards run the fixed lanes and every required module exactly once. The
unsharded `offline` and `tests` profiles remain the full local and
final-qualification lanes.

Set `GATE_LINUX_PROFILES` to a comma-separated profile list when invoking
`verify-linux-container.sh` in `qualify` mode to run the same subset inside the
container. An empty value runs `all`.

`./scripts/verify-linux-container.sh arm64 native <clean-checkout> <out-dir> qualify`
runs the selected profile set (`all` unless `GATE_LINUX_PROFILES` selects a
subset) on native `linux/arm64` in the digest-pinned Alpine container and copies
results and logs to `<out-dir>/linux-qualification/`.
Qualify mode adds `SYS_ADMIN` and `NET_ADMIN` and disables Docker's default
AppArmor profile for that container, which otherwise denies the mounts used by
the inner sandbox. Before running the profiles it checks that the sandbox hides
a directory, preserves the outer mount, permits local sockets and denies
external TCP. The qualification image includes a checksum-pinned native
Linux XSH bootstrap from the existing consumer runtime lock. Before executing
it, qualify verifies the exact lock, byte size, ELF target and SHA-256; before
isolation it verifies the installed package closure and actual immutable
CPython and musl donor files. The selected XSH capability report preserves
the qualified legacy `musl` / `1` marker. A failed check stops qualification;
no Python fallback is selected. The default `verify` mode's execution and
container privilege envelope are unchanged.
On an Apple Silicon host, asking for `linux/amd64 native` is reclassified as
emulated and reported unavailable rather than passed. See
`docs/linux-qualification.md` for the recorded evidence and the workflow shape.

Drift text reports quote native-test area names with single quotes without
Python-style escaping; names containing apostrophes may render differently.
The schema-1 JSON report retains the original names.

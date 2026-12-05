# Z4 proposal

## Sequence entry

**Z4 — portable adapters.** Status: proposed. Gate. Run `./zig build zxsh-parity` and `python3 -I scripts/zxsh-parity.py --native apps/zxsh/zig-out/bin/zxsht --milestone Z4`. Run the module parity and composed witnesses below. The [closing set](../apps/zxsh/compat/progress/Z4.closing.txt) has 14 files and 161 test IDs. All passed on macOS at XSH `2c92eebef`. At proposal, 0 IDs match in the recorded baseline. Z4 adds `archive`, `compression`, `sqlite`, `net` (HTTP, HTTPS, trust and jobs), `dns` and `ssh`. It also adds the `test.mock` and `test.calls` behavior exercised by those adapters.

| Ticket | Consumer or gate | After |
| --- | --- | --- |
| Native test selection | Paired witness IDs in the unchanged SQLite, DNS, net and SSH files | Z3 |
| Archive file compression | `core/tests/test-tar.xsh` (10 IDs) and selected `tests/xsh/stdlib/archive.xsh` cases | Native test selection |
| Compression transform | `tests/xsh/stdlib/compression.xsh` (5 IDs), gzip response in `core/tests/test-curl.xsh` | Native test selection |
| DNS adapter | `core/tests/test-host.xsh` (2 IDs) and selected `tests/xsh/stdlib/dns.xsh` cases | Native test selection |
| Root-bundle validation | `tests/xsh/stdlib/net_trust.xsh` (2 IDs) | Z3 |
| Archive creation | `test_archive_create_evaluates_named_operands_in_written_order` in `tests/xsh/stdlib/archive.xsh` | Native test selection |
| Archive listing | `test_archive_omits_pax_global_headers_from_tar_listing` in `tests/xsh/stdlib/archive.xsh` | Native test selection |
| BPOZ-104 SQLite adapter | 19 non-trace IDs in `tests/xsh/stdlib/sqlite.xsh` and the existing `examples/sqlite-settings.xsh` witness | Native test selection |
| SSH session admission and ownership | Selected `tests/xsh/ssh-connect.xsh` and `tests/xsh/ssh-session.xsh` cases | Native test selection |
| HTTP and HTTPS transfers | `core/tests/test-curl.xsh`, `core/tests/test-wget.xsh`, `tests/xsh/stdlib/net_redirects.xsh`, `tests/xsh/duration-arithmetic.xsh`, `showcase/tests/test-wait-for.xsh` (78 IDs) | Root-bundle validation, DNS adapter, Compression transform |
| BPOZ-105 verified extraction | `tests/xsh/stdlib/archive.xsh`, `showcase/tests/test-archive-unpack.xsh` (22 IDs) | Archive creation, Archive listing, Archive file compression |
| Adapter test mocks | `tests/xsh/lexical-effect-bounds.xsh`, `tests/xsh/runtime-type-contracts.xsh` (13 IDs) | HTTP and HTTPS transfers, DNS adapter |
| Network job ownership | `tests/xsh/resource-ownership.xsh` (29 IDs) and selected `tests/xsh/stdlib/net.xsh` cases | HTTP and HTTPS transfers, Adapter test mocks |
| Bounded network batches | Request and download batch cases in `tests/xsh/stdlib/net.xsh` | HTTP and HTTPS transfers |
| SSH command execution | `tests/xsh/ssh-exec.xsh`, `tests/xsh/ssh-argv.xsh` and the session cases that execute commands | SSH session admission and ownership |
| Z4 gate | Fixed closing set, selected SQLite, DNS, HTTPS and SSH IDs, and the composed witnesses below | Every Z4 ticket closed or blocked |

Counts credit each complete closing-set file to one ticket. Archive creation, listing and file compression also unlock cases in the shared archive file. Its 17 IDs are counted with BPOZ-105. The integrator assigns IDs to the draft tickets and substitutes them in the table.

Keep independent lane changes in adapter-specific files and the named libraries. In particular, archive creation and listing use separate writer and reader files, file compression and transform use separate adapters over `libs/compress`, and DNS, root validation, SSH and SQLite edit their own bindings. Keep network job ownership, transport, batches and test mocks in separate files. Serialize changes to the shared checker, lowerer, IR, verifier, evaluator dispatch, build files and parity baselines at integration. Register each lane there before accepting its paired evidence.

BPOZ-104 starts from the SQLite adapter already landed for BPOZ-118. At this baseline `check.zig` accepts positional `sqlite.open` and argument-free `sqlite.memory`, and `eval.zig` sets a 5 s busy timeout. Finish named `mode` and `busy_timeout`, scoped raw paths, deadline propagation and typed errors using the unchanged SQLite cases. The frontier records `cd`, `with`, `within` and ``this `is` pattern``. Check transaction, result ownership and engine compile options against the pin.

BPOZ-105 owns the extract adapter over `libs/extract`, `libs/archive`, `libs/cpio`, `libs/compress` and `libs/rootfs`. The archive fixture exercises seekable ZIP, TAR and CPIO streams, CRC and outer decoder corruption, collision, traversal, hard links and extraction limits. Its first refusals are `cd`, `match`, `run`, interpolation width specs and ``this `is` pattern``. Keep validation before publication. Use the pinned Rust `crates/xsh-archive/tests/extract.rs` special-file cases and `tests/rooted.rs` privileged owner and device cases for those BPOZ-105 modes.

At the gate, use the unchanged H2 sibling-cancellation ID in `tests/xsh/stdlib/net.xsh` with its required fixture. Use the archive corruption and showcase staging-cancellation IDs, the SQLite lock recovery and rollback IDs, and the SSH timeout and submitted-transport-error IDs against an owned peer. Confirm that a fixture case executes before counting it. The full-file gate uses the pinned macOS inventory.

## Scope decisions for the integrator

The baseline is `e1f1676bcc3a18c828c3f84c3b1583c4ebd632db`. Z5 owns the remaining portable corpus and tooling. A Z4 consumer has a Z4 adapter in its source, an import, a generated script or the XSH applet it launches. The frontier describes the first visible refusals. Read the pinned source closure for calls those refusals hide.

| Held for later work | Pinned evidence |
| --- | --- |
| `tests/xsh/stdlib/sqlite.xsh`, `tests/xsh/fs-path-frame-oracles.xsh`, `tests/xsh/stdlib/net.xsh` | Raw JSONL `test.run_xsht_trace` at lines 240, 147 and 341 respectively. Use individual non-trace IDs as Z4 witnesses. The network file also records fixture skips, including the Linux TLS root-directory test. |
| `tests/xsh/effects.xsh`, `tests/xsh/without.xsh`, `dev/tests/test-archive-discovery.xsh` | The tests invoke `xsht` for tooling behavior, including lint, formatting or test discovery. |
| `tests/xsh/expression-route-oracles.xsh`, `tests/xsh/named-argument-spreading.xsh` | Nested `codec.decode_as` and `template.render` plus unrelated `shlex.join` need the Z5 stdlib. |
| `tests/xsh/stdlib/source_locks.xsh`, `showcase/tests/test-release-pack.xsh` | `stdlib/source_locks.xsh` calls `hash.sha256`. `showcase/release-pack.xsh` needs the Z5 digest methods `Bytes.sha256` and `Digest.hex` to write its manifest. |
| `tests/xsh/lowering-coverage.xsh`, `core/tests/test-network-slices.xsh` | The frontier reports ``test: `linux.run_in_namespaces` with named arguments`` in the first file. The second imports `core/lib/icmp.xsh` and `core/lib/net_sockets.xsh`, which call `linux.socket` and `linux.netlink_request`. |
| `showcase/tests/test-hosts-ping.xsh` | The usage case launches `showcase/hosts-ping.xsh`, which runs external `ping`. The showcase has no Z4 DNS or transport call. |
| `tests/xsh/stdlib/dns.xsh`, all four `tests/xsh/ssh-*.xsh` files | The pinned receipt skipped one DNS ID and 28 SSH IDs for missing fixtures. Keep unchanged selected IDs as Z4 witnesses. |
| `core/tests/test-compress.xsh`, `test-cpio.xsh`, `test-dig.xsh`, `test-hostname.xsh`, `test-nslookup.xsh`, `test-nc.xsh`, `test-ping.xsh`, `test-pinky.xsh`, `test-ss.xsh`, `test-traceroute.xsh`, `test-who.xsh`, `tests/xsh/basic.xsh`, `tests/xsh/stdlib/fs_root_methods.xsh`, `tests/xsh/within.xsh`, `dev/tests/test-gates.xsh`, `dev/tests/test-targets.xsh` | At least one non-pass in `inventory/tests.tsv`. The dev gates and release tooling also exercise later milestone behavior. |

`libs/net/src/dns.zig` provides explicit UDP and one-address host resolution. There is no `libs/dns`. XSH's full host list, reverse lookup and `/etc/resolv.conf` nameserver handling need mechanisms in `libs/net`. `libs/ssh` supplies transport and the exec state machine. The adapter still needs an I/O driver. Test mocks need evaluator support. `libs/extract` lacks seekable ZIP, other outer codecs, owner application and special-file creation at its verified entry point.

Native macOS arm64 qualifies the portable witnesses with their fixtures. Linux system roots, namespace, mount and device behavior require Linux runtime evidence with the requisite capabilities. Cross-builds establish compile, link, target layout and packaging properties. Native Linux x86_64 appliance, architecture and performance qualification is owner-deferred. Emulation supplies supplementary evidence. Z7 production qualification also needs the BPOZ-11 sign-off.

## Reproduce the proposal at its baseline

Run from the lane checkout. The candidate scan includes qualified calls in nested script text and references to known applets, helpers and fixtures. The exclusions are the source decisions above. The inventory filter removes every file with a skipped or failed ID. The frontier check rejects known later labels even if the source scan missed the construct.

<!-- reproduce-z4:start -->
```bash
set -euo pipefail
export LC_ALL=C
base=e1f1676bcc3a18c828c3f84c3b1583c4ebd632db
xsh=/Users/josh/repos/laputa-systems/xsh
compat=apps/zxsh/compat
pin=$(git show "$base:$compat/pins.json" | jaq -er '.target')
test "$(git -C "$xsh" rev-parse "$pin")" = "$pin"

{
  git -C "$xsh" grep -l -P '(?<![\w.])(?:(?:archive|compression|dns|net|sqlite|ssh)\.[a-z_]\w*\s*\(|(?:NetJob|SshSession|SqliteDb|ArchiveEntry|NetResponse|SslConfig|NetError)\b)' "$pin" -- '*.xsh'
  git -C "$xsh" grep -l -P '(?:\b(?:tar|curl|cpio|compress|gzip|xz|zstd|bzip2|wget|host|hostname|dig|nslookup|archive-unpack|release-pack|wait-for|nc|who|pinky|traceroute|ping|ss)\.xsh\b|(?:^|\s)use\s+(?:(?:core|stdlib)\.)?(?:lib\.)?(?:http_transfer|net_diagnostics|resource_producers|source_locks|compress|accounts|ping|tracepath|net_sockets)\b)' "$pin" -- '*.xsh'
} | cut -d: -f2- | sort -u |
awk -F '\t' '
  FILENAME == "-" { candidate[$0] = 1; next }
  FILENAME == ARGV[2] { inventory[$1] = $2; next }
  FILENAME == ARGV[3] || FILENAME == ARGV[4] { earlier[$0] = 1; next }
  FILENAME == ARGV[5] {
    if ($0 ~ /linux\.|run_xsht_trace|\`xsht\`/) later[$1] = 1
    next
  }
  FILENAME == ARGV[6] { passing[$0] = 1; next }
  $1 ~ /::/ {
    split($1, id, "::")
    file = id[1]
    if (!candidate[file] || earlier[file] || later[file]) next
    if (file !~ /^(core\/tests\/|dev\/tests\/|showcase\/tests\/|tests\/xsh\/)/) next
    if (inventory[file] !~ /^(core-test|dev|showcase|test)$/) next
    total[file]++
    if ($2 != "passed") reject[file] = 1
    if (passing[$1]) matches[file]++
  }
  END {
    split("tests/xsh/effects.xsh tests/xsh/expression-route-oracles.xsh tests/xsh/fs-path-frame-oracles.xsh tests/xsh/named-argument-spreading.xsh tests/xsh/stdlib/source_locks.xsh tests/xsh/stdlib/sqlite.xsh tests/xsh/without.xsh core/tests/test-network-slices.xsh showcase/tests/test-hosts-ping.xsh showcase/tests/test-release-pack.xsh", excluded, " ")
    for (i in excluded) reject[excluded[i]] = 1
    for (file in total) {
      if (reject[file]) continue
      print file
      files++
      ids += total[file]
      matched += matches[file]
    }
    printf "# %d files, %d macOS-reference IDs, %d matching at proposal.\n", files, ids, matched
  }
' - <(git show "$base:$compat/inventory/files.tsv") \
    <(git show "$base:$compat/progress/Z2.closing.txt") \
    <(git show "$base:$compat/progress/Z3.closing.txt") \
    <(git show "$base:$compat/progress/frontier.tsv") \
    <(git show "$base:$compat/progress/passing.txt") \
    <(git show "$base:$compat/inventory/tests.tsv") |
sort | awk -v pin="${pin:0:9}" '
  BEGIN { printf "# Proposed Z4 closing set at XSH %s. See docs/roadmap.md.\n", pin }
  { print }
'
```
<!-- reproduce-z4:end -->

## Ticket records

All proposed priorities are P2. The integrator assigns ticket IDs and records the dependencies from the Sequence entry.

```json
[
  {
    "priority": "P2",
    "title": "zxsh lacks HTTP and HTTPS transfers",
    "area": "XSH campaign Z4",
    "where": "libs/http, libs/tls, libs/trust, libs/net, libs/rootfs, apps/zxsh/src",
    "problem": "tests/xsh/stdlib/net_redirects.xsh, tests/xsh/duration-arithmetic.xsh, core/tests/test-curl.xsh, core/tests/test-wget.xsh and showcase/tests/test-wait-for.xsh need net.request and net.download. The frontier exposes `net.request`. Process forms and nested script refusals obscure the other calls.",
    "recommendation": "Map XSH requests, durations and NetError to the pooled client. Bind request, download, upload and named pool lifecycle where tests/xsh/stdlib/net.xsh exercises them. Apply redirect replay and credential rules, wire explicit and platform trust, and stage downloads. Run the five closing files (78 IDs) and the unchanged HTTP and HTTPS transport witnesses.",
    "fix_with": "reference-parity",
    "effort": "L"
  },
  {
    "priority": "P2",
    "title": "zxsh lacks network job ownership",
    "area": "XSH campaign Z4",
    "where": "libs/net Runtime, libs/http h2.client.tls_mux, apps/zxsh/src",
    "problem": "tests/xsh/resource-ownership.xsh and tests/xsh/stdlib/net.xsh exercise net.start and NetJob wait, cancel and scope release. The frontier stops at spawn, wait, within and defer before the network job calls.",
    "recommendation": "Wrap one runtime handle per owned job. Preserve alias identity, single consumption and retirement on abandonment, cancellation and scope exit. Run the 29 closing IDs and the unchanged NetJob ownership and H2 sibling-cancellation witnesses with their fixtures.",
    "fix_with": "reference-parity",
    "effort": "L"
  },
  {
    "priority": "P2",
    "title": "zxsh cannot mock native adapter calls in tests",
    "area": "XSH campaign Z4",
    "where": "apps/zxsh/src test evaluator and DNS and HTTP dispatch",
    "problem": "tests/xsh/lexical-effect-bounds.xsh and tests/xsh/runtime-type-contracts.xsh need test-scoped replies and call records. The first file exposes `test.mock` and `test.calls`. The second checks preservation of a typed error returned by a DNS mock.",
    "recommendation": "Implement evaluator-owned argument matching, usage counts and call recording for the Z4 adapters. Use the 13 closing IDs and the unchanged mock cases in tests/xsh/stdlib/dns.xsh and tests/xsh/stdlib/net.xsh. Keep live transport out of mock handling.",
    "fix_with": "reference-parity",
    "effort": "M"
  },
  {
    "priority": "P2",
    "title": "zxsh lacks archive file compression",
    "area": "XSH campaign Z4",
    "where": "libs/compress, libs/rootfs, apps/zxsh/src archive codec adapter",
    "problem": "core/tests/test-tar.xsh launches core/tar.xsh, which calls archive.compress and archive.decompress_bytes. tests/xsh/stdlib/archive.xsh calls those and archive.decompress. The frontier exposes `run` forms for the applet and `cd`, `match` and `run` in the module file.",
    "recommendation": "Adapt file and byte decoding, format inference, level validation, bounds and destination collision to the codecs. Run the 10 tar IDs and unchanged archive compression and limit cases.",
    "fix_with": "reference-parity",
    "effort": "M"
  },
  {
    "priority": "P2",
    "title": "zxsh lacks the compression transform adapter",
    "area": "XSH campaign Z4",
    "where": "libs/compress, apps/zxsh/src compression module",
    "problem": "tests/xsh/stdlib/compression.xsh exposes `compression.transform` and `compression.transform` with named arguments. core/tests/test-curl.xsh launches core/curl.xsh, which uses the transform for gzip responses.",
    "recommendation": "Bind path and stdin/stdout forms, codec chains, auto-detection, pass-through and typed option failures. Run all five unchanged compression IDs and the gzip response case in test-curl.xsh. Check gzip_name with unchanged IDs in core/tests/test-compress.xsh.",
    "fix_with": "reference-parity",
    "effort": "M"
  },
  {
    "priority": "P2",
    "title": "zxsh lacks the DNS adapter",
    "area": "XSH campaign Z4",
    "where": "libs/net/src/dns.zig, libs/net/README.md, apps/zxsh/src DNS binding",
    "problem": "tests/xsh/stdlib/dns.xsh exposes `dns.lookup`, `dns.resolve_host`, `dns.reverse` and `dns.nameservers`. core/tests/test-host.xsh and core/tests/test-wget.xsh launch consumers. libs/net has explicit UDP and one-address resolution. The pinned contract also needs the full distinct host list, reverse lookup and resolver configuration.",
    "recommendation": "Add the missing host mechanisms to libs/net and bind all four XSH calls, results and errors. Run both test-host.xsh IDs plus the unchanged DNS argument, localhost and explicit-server cases with an owned fixture.",
    "fix_with": "reference-parity",
    "effort": "M"
  },
  {
    "priority": "P2",
    "title": "zxsh lacks root-bundle validation",
    "area": "XSH campaign Z4",
    "where": "libs/trust/src/bundle.zig, libs/trust/README.md, apps/zxsh/src trust binding",
    "problem": "tests/xsh/stdlib/net_trust.xsh exposes `net.validate_root_bundle` and this match subject. The adapter must return the typed trust error for malformed material.",
    "recommendation": "Bind strict bundle validation and map acceptance and typed failures to XSH. Run both unchanged net_trust.xsh IDs, including the valid-plus-invalid PEM case.",
    "fix_with": "reference-parity",
    "effort": "S"
  },
  {
    "priority": "P2",
    "title": "zxsh lacks archive creation",
    "area": "XSH campaign Z4",
    "where": "libs/archive TAR writer, libs/cpio, libs/compress, libs/rootfs, apps/zxsh/src archive writer",
    "problem": "tests/xsh/stdlib/archive.xsh and showcase/tests/test-archive-unpack.xsh call archive.create. The frontier reports `cd`, `match`, `run` and interpolation width specs before it reaches the missing archive binding.",
    "recommendation": "Bind TAR and CPIO creation with named operand order, source paths, metadata and output publication. Run the unchanged operand-order ID and the creation cases in archive.xsh. Count the shared archive IDs at BPOZ-105.",
    "fix_with": "reference-parity",
    "effort": "M"
  },
  {
    "priority": "P2",
    "title": "zxsh lacks archive listing",
    "area": "XSH campaign Z4",
    "where": "libs/archive TAR and ZIP readers, libs/cpio, libs/compress, apps/zxsh/src archive reader",
    "problem": "tests/xsh/stdlib/archive.xsh lists paths, bytes and process streams. `cd`, `match` and `run` appear on the frontier before archive.list. The adapter needs lazy entries, budgets, typed read errors and seekability checks.",
    "recommendation": "Adapt streaming TAR and CPIO and seekable ZIP. Run the unchanged PAX global-header listing ID first, then the stream, budget and trailer cases in archive.xsh. Count the shared archive IDs at BPOZ-105.",
    "fix_with": "reference-parity",
    "effort": "M"
  },
  {
    "priority": "P2",
    "title": "The paired runner cannot select native witness IDs",
    "area": "XSH campaign Z4",
    "where": "apps/zxsh/src/main_xsht.zig, scripts/zxsh-parity.py, pinned XSH xsht test --exact-id",
    "problem": "The native runner prepares whole files. tests/xsh/stdlib/sqlite.xsh and tests/xsh/stdlib/net.xsh mix Z4 witnesses with raw xsht traces. Their frontier stops at `within` and other earlier forms. Whole-file preparation can reject an unrelated body before a selected witness executes.",
    "recommendation": "Add opt-in exact-ID pairing for unchanged SQLite, DNS, net and SSH files. Select the Zig test before checking unselected bodies. Compare both reports by pinned ID and require the requested fixture to execute. Keep the default whole-file preparation and closing-set gate.",
    "fix_with": "reference-parity",
    "effort": "M"
  },
  {
    "priority": "P2",
    "title": "zxsh lacks bounded network batches",
    "area": "XSH campaign Z4",
    "where": "libs/net Runtime, libs/http origin pool, apps/zxsh/src batch adapter",
    "problem": "tests/xsh/stdlib/net.xsh exercises net.request_many and net.download_many. The frontier first reports within and redirections and pipelines. The XSH adapter must preserve ordered per-item results and bound concurrent and queued work.",
    "recommendation": "Run batches over the shared transfer adapter and one absolute deadline per admitted request. Run the unchanged batch, error and HTTPS H2 cases with their fixtures.",
    "fix_with": "reference-parity",
    "effort": "M"
  },
  {
    "priority": "P2",
    "title": "zxsh lacks SSH session admission and ownership",
    "area": "XSH campaign Z4",
    "where": "libs/ssh transport, xsh_trust and userauth, apps/zxsh/src SSH connection adapter",
    "problem": "tests/xsh/ssh-connect.xsh and tests/xsh/ssh-session.xsh require opaque SshSession, typed certainty and strict host and identity admission. The visible frontier labels are `match` and this `is` pattern.",
    "recommendation": "Bind ssh.connect, connect_all, info, close and certainty to the library and scope cleanup. Use the unchanged options, opacity, pin, known_hosts and admission witnesses. Enable the owned peer cases that need a session.",
    "fix_with": "reference-parity",
    "effort": "L"
  },
  {
    "priority": "P2",
    "title": "zxsh lacks SSH command execution",
    "area": "XSH campaign Z4",
    "where": "libs/ssh exec, apps/zxsh/src SSH command driver",
    "problem": "tests/xsh/ssh-argv.xsh and tests/xsh/ssh-exec.xsh exercise ssh.exec. The frontier stops at `match`, `spawn`, `wait` and this `is` pattern. libs/ssh supplies the command state machine, and the caller owns transport I/O, deadlines and file streams.",
    "recommendation": "Drive the command over an owned session. Preserve capture and file-stream semantics, cancellation, submission certainty and the no-replay rule. Run unchanged argv, status, capture, timeout and transport-loss IDs against the owned peer.",
    "fix_with": "reference-parity",
    "effort": "L"
  }
]
```

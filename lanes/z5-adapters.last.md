All 12 tests in `tests/xsh/xsh-cli.xsh` match the pinned Rust outcomes. The full native inventory finished with zero differences or rejected tests, and both sweeps passed. I pushed `campaign/z5-adapters` at `dff0b4b5`. The worktree is clean.

| Ticket | Result |
|---|---|
| BPOZ-266 | **Partial.** `ef719517` fixed both CLI fixtures. `247baa9f` fixed help, option and subcommand diagnostics, and the erased-record match. `dff0b4b5` fixed queued deadlines, retired-agent cleanup, independent TLS handshake deadlines, and parallel `ssh.connect_all`. `e9c6ea54` and `7e92776e` covered Bytes stdin, returned stats, and SQLite interruption. TLS 1.2 and `/etc/laputa/trust-policy` remain open. The standalone `tls12-only.tsv` in `aa08c881` still shows Rust returning HTTP 200 and zxsh refusing negotiation. |
| BPOZ-277 | **Partial.** `badf6ae6` fixed symlink errno and `1d63bcea` fixed hidden-path discovery. `gzip-length.tsv` still reports 79 bytes in Rust and 80 in zxsh for identical 2,048-byte TAR payloads. `non-ca-anchor.tsv` still shows both clients rejecting an untrusted leaf and only Rust accepting it as an explicit anchor. |
| BPOZ-276 | **Closed** by `d73c6685`. The poisoned-field regression proved the HTTP/2 lifetime bug. The mux now discards abandoned requests before opening their streams. |
| BPOZ-275 | **Closed** by `1b842077`, `b5499b41`, and `b6b1efdc`. Compressed archives use bounded streaming with cancellation and staging cleanup. |
| BPOZ-282 | **Closed** by `4856f002` and `7c95b1ac`. Checker diagnostics, refusal and witness controls, and SSH session locking are covered. |

### Proof

The commands below use the [proof script](/Users/josh/repos/big-pile-of-zig/.work/wt/z5-adapters/.work/tmp/z5-proof.sh), which records the exact case arguments, fixture wrappers, and shared-slot commands.

| Command | Exit | Decisive result |
|---|---:|---|
| `build-slot.sh ./zig build zxsh-build -Doptimize=ReleaseSafe --prefix "$TMPDIR/cli" -j2` | 0 | Built `zxsh` and `zxsht`. |
| `sh .work/tmp/z5-proof.sh paired` | 0 | `33 of 33 case(s) matched; 0 differ, 0 invalid` |
| `sh .work/tmp/z5-proof-ssh.sh cli` | 0 | `1 of 1 case(s) matched; 0 differ, 0 invalid` |
| `sh .work/tmp/z5-proof.sh cli-only` | 1 | 12 passed, 0 unsupported, 0 differ, 0 rejected. |
| `sh .work/tmp/z5-proof.sh targeted` | 1 | 202 tests in 15 files, 0 differ, 0 rejected. |
| `sh .work/tmp/z5-proof.sh app` | 0 | `547/549 tests passed (2 skipped)` |
| `sh .work/tmp/z5-proof.sh check` | 0 | `35/35 steps succeeded` |
| `build-slot.sh ./zig build test-unit -Dmodule=http --summary all -j2` | 0 | `14/14 steps succeeded` |
| `sh .work/tmp/z5-proof.sh base-sweep` and `sh .work/tmp/z5-proof.sh sweep` | 0 each | Both swept 1,569 files with 0 divergent, 0 invalid, and 6 unmeasured. `api-tool` and `xsh-cli` moved from unsupported to match. |
| `sh .work/tmp/z5-proof.sh native` | 1 | 15,877 tests in 1,072 files. 6,724 passed, 595 skipped, 8,558 unsupported, and 0 differences, rejected, missing, extra, or spurious. |

All three native exit-1 results report the same ratchet gain of 12 CLI IDs, with zero lost from the lane’s 7,307-ID baseline. The 69 IDs absent relative to main’s 7,371-ID ratchet are all integration-batch additions. GNU `od` passed the runner’s scaled retry after the reference took 279 seconds.

The supplemental Z4 witness runs scored 52–53 of 55. Isolated runs on `d260fb91` reproduced the intermittent SSH missing exit status and HTTP/2 dispatch failure. No new Rust defect surfaced. The earlier `env.Path.HOME` defect remains reproducible with `pure f() -> Bool { let p = env.Path.HOME; p is Ok(_) }`, which the pin rejects with `check.module-member`.

ACCEPTANCE: met
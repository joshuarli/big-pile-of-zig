# Rust XSH reference runs

The macOS runs use XSH's `verification` profile on macOS arm64 (10 cores).
The Linux x86-64 musl runs use the same profile in the pinned
`Dockerfile.test` image.

## Linux x86-64 musl

The native qualification target is recorded under
`../inventory/linux-x86-64-musl/<revision>/reference.json` and `tests.tsv`.
Its `reference.json` embeds the build and run provenance: source revision,
`Cargo.lock` and `Dockerfile.test` SHA-256, container image name and digest,
Rust and LLVM versions, C compiler, linker and environment, plus the
`xsh`, `xsht` and `xsh-test-helper` hashes. Build inside the container with

```sh
cargo build --locked --profile verification --target x86_64-unknown-linux-musl \
  -p xsh -p xsht --bin xsh --bin xsht --bin xsh-test-helper
```

from a clean worktree at the pin, then run
`TMPDIR=/tmp ./target/x86_64-unknown-linux-musl/verification/xsht test --events-jsonl EVENTS`
from the repository root as the non-root container user `compat` (uid 1000).
The `065c8f98` record was requalified on 2026-12-17 from a fresh build at the
pin because the earlier recorded Linux hashes could not be reproduced by
rebuilding the exact revision in the pinned image; the fresh non-root run
selected 17,166 tests: 16,821 passed, 8 failed and 337 skipped. Reference hash
checks still reject any binary that differs from the recorded `xsh`, `xsht` or
helper digest.

## Runs

| Run | Revision | Result |
| --- | --- | --- |
| Native suite, `xsht test --events-jsonl` | `065c8f9889fd66af89a88f73cb46bd0fcc00a312` (current target, Linux x86-64 musl) | 17,166 selected: 16,821 passed, 8 failed, 337 skipped, none timed out. Requalified at the pin as `compat` uid 1000. See `inventory/linux-x86-64-musl/<revision>/reference.json` and `tests.tsv`. |
| Native suite, `xsht test --events-jsonl` | `2c92eebef38921a7177569b86d12e3c5a4bd7936` (previous target, macOS 27.2.1) | 15,877 selected: 14,542 passed, 1,321 skipped, 14 failed, none timed out. All 867 Z2 closing-set IDs passed. See `macos-arm64.json` and `../inventory/tests.tsv`. |
| Native suite, `xsht test --events-jsonl` | `389b6ab570f1ac8dd39645d4c909af0413895908` (previous target, macOS 27.2.1) | 15,804 selected, 14,475 passed, 1,320 skipped with named limitations, 9 failed, none timed out. All nine failures are in `dev/tests/test-gates.xsh`. See `macos-arm64.json` and `../inventory/tests.tsv`. |
| Native suite, `xsht test --events-jsonl` | `3b22d0a44423248a379129e6dd55a6f8dd705cf5` (previous target) | 15,717 selected, 14,387 passed, 1,321 skipped, 9 failed, none timed out. |
| Native suite, `xsht test --events-jsonl` | `4f9f956912af3c1b9d6b2a5851a6aae4d88196a2` (previous target) | 15,687 selected, 14,359 passed, 1,321 skipped, 7 failed, none timed out. The seven system-report tests had mismatched module contract defaults and pass at `3b22d0a44` and later. |
| Native suite, `xsht test --events-jsonl` | `abfcce22b1770814e60c861ff72731b22055f8b1` (the previous target) | 15,675 selected: 14,358 passed, 1,317 skipped, none failed or timed out |
| `cargo dev test macos --ci` | `abfcce22b1770814e60c861ff72731b22055f8b1` (the previous target) | Exit 0. Every Rust lane passed: integration 281, lib 3,140, `xsht` integration 167, `core_compat_extra` 52, soundness 18 and the smaller suites; its native suite passed 14,358 with 1,317 skipped and none failed |

## What the target fixed

`95e01dd7` did not build `xsht` on macOS and, once it did, 30 native tests
failed; 15 of them failed reproducibly when rerun alone. The 11 commits
`bcc012704`..`abfcce22b` fix them, `core_compat_extra`'s and
`program_image`'s macOS assumptions, give three CPU-bound tests explicit
budgets (each took 115-121 s in a full run against the default 120 s), and
make the `sort` descriptor-limit cases close stray low descriptors. All are
changes to tests and to `xsht`'s non-Linux build; the language and runtime
are unchanged.

XSH-198 records the cause of the `sort` failures: macOS has no atomic
close-on-exec for `pipe` or `socket`, so a child can inherit a descriptor
another thread is creating; a diagnostic run showed an inherited socket.

The `2c92eebef` receipt uses umask `022`, Python 3.15, and default signal
handlers. Nine failures are in `dev/tests/test-gates.xsh`, four in the
`sed` corpus, and one in `tests/xsh/stdlib/process_prims.xsh` (setting a
resource limit returned `EINVAL`). They are recorded as failures, not skips.
The four `sed` failures describe the recording checkout, not XSH: its files
were mode 600, and the `sed` tables expect the fixtures' mode 644. In a tree
with the modes Git records, the reference passes all four. The parity runner
therefore scores a test recorded as failed against a reference run of the
same staged file (`live_failure_verdicts` in `scripts/zxsh-parity.py`).

## Reproducing

The `389b6ab57` gate failures exercise Linux-shaped fixtures on macOS.
`acec152ce` selects `/proc/self/exe` from the fixture's Linux host context,
so the product observer cannot launch. To reproduce, run
`xsht test --exact-id dev/tests/test-gates.xsh::test_cargo_harness_reports_required_results`
from the XSH checkout.

Run from a checkout whose path leaves Unix socket paths under 104 bytes, with
`TMPDIR` outside it, default dispositions for INT, TERM, QUIT, HUP, PIPE and
XFSZ (`docs/TESTING.md` in XSH), and a `PATH` whose `sh` and `python3` are a
plain POSIX shell and Python 3.11 or later. `TMPDIR` must be a real directory
the user owns, not under `/tmp`: `/tmp` is a symlink to `/private/tmp`, which
breaks the canonical-path tests, and files created there take the `wheel`
group, which breaks the ownership tests. `openssl` on `PATH` must be OpenSSL
(Homebrew's), not the system LibreSSL, whose `s_server` rejects the TLS
tests' `-accept host:port`. The `4f9f9569` run used `TMPDIR=$HOME/.xt` and
`PATH=/bin:<dir with python3 3.15>:/opt/homebrew/bin:/usr/bin:/usr/sbin:/sbin`;
in it four `dev/tests/test-lifecycle.xsh` tests skip with `requires writable
gate scratch`, which passed in the `abfcce22` run. Use umask `022` and include `python3.15` on `PATH` for tests that invoke that name explicitly. Then build
`cargo build --locked --profile verification --target aarch64-apple-darwin -p xsh -p xsht -p xshi`
and run `target/aarch64-apple-darwin/verification/xsht test --events-jsonl EVENTS`
from the checkout root. The `389b6ab57` run used a user-owned `TMPDIR`
outside the XSH checkout, `/bin/sh`, Python 3.15 and Homebrew OpenSSL 3.
The historical `macos-arm64.json` and `../inventory/tests.tsv` are retained
at their recorded pin. For a new pin, run
`scripts/zxsh-inventory.py --xsht XSHT --macos-events EVENTS` on native
Darwin arm64. On native Linux x86-64 use the owned static musl reference,
`--linux-events EVENTS`, and `--reference-provenance PROVENANCE.json`; the
Linux receipt requires provenance and the `xsh-test-helper` hash. Each writes
separate outcomes and a reference receipt under `../inventory/PLATFORM/REVISION/`.

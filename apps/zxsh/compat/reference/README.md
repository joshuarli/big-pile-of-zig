# Rust XSH on macOS

The reference `zxsh` is compared with, on the host it is developed on: macOS
27.2 arm64 (10 cores), XSH built with its `verification` profile.

## Runs

| Run | Revision | Result |
| --- | --- | --- |
| Native suite, `xsht test --events-jsonl` | `4f9f956912af3c1b9d6b2a5851a6aae4d88196a2` (the target since 2026-11-30) | 15,687 selected: 14,359 passed, 1,321 skipped with named limitations, 7 failed, none timed out (`macos-arm64.json`; per test in `../inventory/tests.tsv`). The 7 failures are all in `tests/xsh/system-report-collect.xsh`: `b8dfd900` made parameter defaults part of module contracts, and that test's module still exports defaults its contract omits. They fail the same way when rerun alone. |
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

## Reproducing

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
gate scratch`, which passed in the `abfcce22` run. Then build
`cargo build --locked --profile verification --target aarch64-apple-darwin -p xsh -p xsht -p xshi`
and run `target/aarch64-apple-darwin/verification/xsht test --events-jsonl EVENTS`
from the checkout root. `scripts/zxsh-inventory.py --macos-events EVENTS`
regenerates `macos-arm64.json` and `../inventory/tests.tsv`.

# Rust XSH on macOS

The reference `zxsh` is compared with, on the host it is developed on: macOS
27.2 arm64 (10 cores), XSH built with its `verification` profile.

## Runs

| Run | Revision | Result |
| --- | --- | --- |
| Native suite, `xsht test --events-jsonl` | `abfcce22b1770814e60c861ff72731b22055f8b1` (the target) | 15,675 selected: 14,358 passed, 1,317 skipped with named limitations, none failed or timed out (`macos-arm64.json`; per test in `../inventory/tests.tsv`) |
| `cargo dev test macos --ci` | `ebf12873d48a26726f58737c737beb63b3765f89` | Every Rust lane passed: integration 281, lib 3,140, `xsht` integration 167, `core_compat_extra` 52, soundness 18 and the smaller suites |

The commits after `ebf12873` change only native `.xsh` tests, which the
first run covers.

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
plain POSIX shell and Python 3.11 or later. Then build
`cargo build --locked --profile verification --target aarch64-apple-darwin -p xsh -p xsht -p xshi`
and run `target/aarch64-apple-darwin/verification/xsht test --events-jsonl EVENTS`
from the checkout root. `scripts/zxsh-inventory.py --macos-events EVENTS`
regenerates `macos-arm64.json` and `../inventory/tests.tsv`.

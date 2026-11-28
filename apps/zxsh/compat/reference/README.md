# Rust XSH on macOS

The reference `zxsh` is compared with, on the host it is developed on: macOS
27.2 arm64 (10 cores), XSH built with its `verification` profile.

## Runs

| Run | Revision | Result |
| --- | --- | --- |
| Native suite, `xsht test --events-jsonl` | `70c4f59001b398706f7c24dd17da1556007972ed` | 15,675 selected: 14,356 passed, 1,317 skipped with named limitations, 1 failed, 1 timed out (`macos-arm64.json`; per test in `../inventory/tests.tsv`) |
| `cargo dev test macos --ci` | `ebf12873d48a26726f58737c737beb63b3765f89` (the target) | Every Rust lane passed: integration 281, lib 3,140, `xsht` integration 167, `core_compat_extra` 52, soundness 18 and the smaller suites. Its native suite: 14,357 passed, 1,317 skipped, 1 failed |

The commits between the two revisions change one test's timeout, two Rust
tests and `TODO.md`; the native test set is the same.

The failures left are intermittent under a full parallel run and pass alone:

- `core/tests/test-uu-sort-2.xsh::test_uu_sort_merge_batch_size_with_limit`
  runs `sort` under `ulimit -n 7`. macOS has no atomic close-on-exec for
  `pipe` or `socket`, so a child can inherit a descriptor another thread is
  creating; a diagnostic run showed an inherited socket. XSH-198 owns the fix.
- `dev/tests/test-gates.xsh::test_core_workload_scenarios_require_explicit_selection`
  timed out at `70c4f59`; `1f738519f` gave it an explicit budget.
- `core/tests/test-gnu-misc.xsh::test_gnu_misc_nohup_log` failed once in the
  `ebf12873` run and passed 5 of 5 alone.

## What the target fixed

`95e01dd7` did not build `xsht` on macOS and, once it did, 30 native tests
failed. Rerun alone, 15 failed reproducibly, all from host dependence in the
tests; the commits `bcc012704`..`ebf12873d` fix them and `core_compat_extra`'s
and `program_image`'s macOS assumptions.

## Reproducing

Run from a checkout whose path leaves Unix socket paths under 104 bytes, with
`TMPDIR` outside it, default dispositions for INT, TERM, QUIT, HUP, PIPE and
XFSZ (`docs/TESTING.md` in XSH), and a `PATH` whose `sh` and `python3` are a
plain POSIX shell and Python 3.11 or later. Then build
`cargo build --locked --profile verification --target aarch64-apple-darwin -p xsh -p xsht -p xshi`
and run `target/aarch64-apple-darwin/verification/xsht test --events-jsonl EVENTS`
from the checkout root. `scripts/zxsh-inventory.py --macos-events EVENTS`
regenerates `macos-arm64.json` and `../inventory/tests.tsv`.

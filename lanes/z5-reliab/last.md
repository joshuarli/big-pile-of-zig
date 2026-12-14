**BPOZ-311 remains open.** ReleaseSafe zxsht reproduced `test_cat_keeps_carriage_returns_unless_shown` twice in 500 loaded runs of the unchanged cat file. Across those runs, 16 failed. The pinned Rust runner had 8 failures in 800 loaded cat runs. Both runners exposed `fs-stat: /dev/fd/1: Bad file descriptor (os error 9)`.

A concurrent Darwin probe reproduced `stat("/dev/fd/1")` returning `EBADF` while `fstat(1)` succeeded in the same process. The minimal XSH reproducer returned the same diagnostic and exit 3 in 8 of 8 zxsh processes and 7 of 8 pinned Rust XSH processes. I stopped at the lane’s host and parity boundary. The branch remains clean at `64cb7eeb`, with no commits or issue filed. **BPOZ-312 and BPOZ-180 were not started.**

Run eight copies of this script concurrently, each with stdout redirected to its own regular file, under either interpreter:

```xsh
for _ in range(10000) {
  let _ = fs.stat(p"/dev/fd/1", follow_symlinks: true)?
}
```

The lane proof commands used `REF=/Users/josh/.xsh-z2-2c92eebef/target/aarch64-apple-darwin/verification/xsh`. The parity wrapper changed only the scratch directory so staging stayed inside the worktree.

| Command | Exit | Decisive output |
|---|---:|---|
| `python3 -I .work/tmp/cat-repro.py .work/tmp/base/bin 5 100` | 1 | `500 zxsht cat runs, 16 failed` |
| `python3 -I .work/tmp/cat-repro.py "$(dirname "$REF")" 8 100` | 1 | `800 xsht cat runs, 8 failed` |
| `python3 -I .work/tmp/lane-parity.py --reference "$REF" --native .work/tmp/base/bin/zxsht --native-only core/tests/test-cat.xsh` | 0 | `13 tests in 1 files: 11 passed as recorded, 2 skipped as recorded, 0 unsupported, 0 differ, 0 in rejected files, 0 missing, 0 extra, 0 spurious` |

The base sweep was canceled while waiting for a native slot and exited 143 without a summary. Paired selection, app tests, `check lint`, the final sweep, and the full native inventory were not run.

ACCEPTANCE: not met
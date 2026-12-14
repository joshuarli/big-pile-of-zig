# BPOZ-21: fuzz mutation failure returns success

At big-pile-of-zig base d260fb91, run from the repository root with the pinned Zig 0.17.1 launcher:

```sh
ZIG_LOCAL_CACHE_DIR="$PWD/.work/zig-cache" TMPDIR="$PWD/.work/tmp" ./zig build fuzz -Dmodule=http -Doptimize=ReleaseSafe --fuzz=10K --summary all
```

The captured run used seed `0x585d38b5` and reported `h3.frame.test.fuzz parse against a bounded model` as failed with `expected 36, found 11`, then printed `Build Summary: 6/6 steps succeeded; 602/602 tests passed` and exited 0. The saved Smith input was `24000000587a08425a826c9994d0867cbe1a55067ec1a97954eb3af53e048e16e0f1eba4b34bd318` (the first four bytes encode the input length). The model assertion has since been corrected, so use that base revision to reproduce. Corpus replay alone succeeds and is a distinct phase.

In the pinned toolchain, `lib/zig/compiler/Maker/Step/Run.zig` `FuzzTestRunner` saves the input and returns `step.fail` for the failing test (around line 1454). `lib/zig/compiler/Maker/Fuzz.zig` `fuzzWorkerRun` (around line 248) catches `error.MakeFailed`, calls `maker.printErrorMessages`, and returns without propagating the failure to the build status. Its `else` branch likewise logs and returns. A fix must make mutation failure cause a nonzero top-level exit without treating successful corpus replay as mutation success. Do not use the crash file's mere existence as a status: it can be stale from a prior run.

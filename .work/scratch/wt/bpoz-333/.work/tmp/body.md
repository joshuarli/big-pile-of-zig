## Summary
- The symlink swap race test now makes both outcomes (an inside open and a refusal) deterministic: the swapper holds the directory state and the symlink state until the opener has completed two opens in it, so one open runs wholly inside each state. Opens during each transition still race, which is what the test exists for.
- The opener runs at least 800 opens and keeps going until it has seen an inside open, a refusal and a swap. If that has not happened after 20 s it fails with the counts instead of a bare `expect`.
- The INSIDE content assertion (a SECRET read fails the test) is unchanged.

## Evidence
All runs are the compiled `root_test.zig` binary on x86_64 Linux, looped from a shell.
- Injected scheduling delay (opener starts 50 ms late, swapper holds the symlink for 400 ms), old test: 0 of 5 passed, every run failed at `observed_inside > 0`, the failure from BPOZ-333.
- Old test, no injection: 50 of 50 passed here. The race needs a slow scheduler such as the arm64 runner.
- New test, same injected delays (50 ms opener start, 5 ms extra swapper hold): 50 of 50 passed.
- New test, no injection: 60 of 60 passed.
- `./zig build test-unit -Dmodule=rootfs` and `./zig build lint` exit 0.

Closes BPOZ-333

🤖 Generated with [Claude Code](https://claude.com/claude-code)

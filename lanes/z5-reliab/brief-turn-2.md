BPOZ-311 is settled: the cause is a macOS /dev/fd race shared by the Rust oracle; it is filed upstream (laputa-systems/xsh#175) and the ticket is blocked on it. Do not change anything for it.

Now do BPOZ-312, then BPOZ-180, as briefed. Use parity case local/bpoz192-plan-hook (repeat it, for example 200 runs at modest concurrency through native-slot.sh) to reproduce 312 before fixing; if it does not reproduce in 1,000 runs, report the attempt and move on to 180. All brief rules and lane checks stand; run the full lane checks once at the end.

# BPOZ-314: historical tee failure remains unattributed

**Disposition: HOLD_HISTORICAL_CAUSE_UNKNOWN.** No runtime, fixture, timeout,
ratchet, reference or selection change. Do not close #48 or interpret
non-recurrence as a repair.

The reported one-of-twenty failure is the exact test
`core/tests/test-uu-tee.xsh::test_uu_tee_linux_only_pipe_error_warn_nopipe_3`.
The audited historical BPOZ commit `218553f85256a05ef3441fcd175510709ae84780`
(tree `bfea5443c41d362ca26606e09f7d302e34df73e5`) declares XSH target
`2c92eebef38921a7177569b86d12e3c5a4bd7936` in its pins, despite the later
historical replay discussion referring to 6aa5. This establishes the
source pin, not the binary identity of the inaccessible failing run. The
test source is the same Git blob `910a9984ada21615ed865cea6347e094099a6429`
at 2c92, 6aa5 and b293. The historical protected inventory contains the ID.
Historical ordinary run 49229355206, jobs 151449364390 and 151449364592, and
package artifact 16725623065 contain unrelated package failures/aggregate
receipts, not the original failing native case's event, stderr, output
bytes, stage times or binary identity. Thus the failure class remains
unknown.

## Source-conditional observations

The test creates a numbered 588,895-byte input; its shell FIFO rendezvous
opens writer FD4, writes a newline, waits for the reader to exit, then
executes the actual uu launcher/tee with stdout on the now readerless
FIFO. A 10-second process-plan timeout does not include input preparation
or post-run output comparison. An 18.1-second passing whole-test duration
is not evidence of an actual process timeout. The fixture's handshake and
main tee loop are unchanged in intent. The 2c92 tee implementation blob
`d5fbfb0dfbb4eb1d2f74cac6d737c9b77357073d` differs from the b293 implementation
`2169bd15a4ed6de92dd88b7ca909359672f9c295` in output classification
(stat via /dev/fd versus unix.fd_stat) and raw argv handling; the
`libs/process/src/root.zig` collect feed/drain body is identical in the
historical versus audited b149 source (6,685 bytes, SHA-256
`b9c5f1b5e63151dfc56b6276e574ace26813060c79df531fa40a8762b8807a91`).

One real, **conditional** source difference worth observing: zio's
`thread_pool.zig` changed from blob
`03d3f3346c2e2929b6229dce7037b7e6892af87e` (218553f8) to
`05f9193011b1d567dfff8e756396dca3e0dcdef9` (audited b1491f82). The old
`submit` reserves a worker, releases the lock and tries spawning; on
failure it logs "Failed to spawn thread" and leaves the work queued until
a worker becomes free or another submit initiates a spawn. The new version
holds the queue mutex through spawn decision and, on failure, removes the
specific queued item and executes it via `runInline`. If a historical
worker spawn failed and no suitable worker/next submit existed, work
could indefinitely wait. No original spawn error, resource-exhaustion
receipt, queued-job observation or proof this test exercised that branch
was recovered. This is not causal attribution. No source patch proposed.

## Evidence and next admissible diagnostic

Earlier GNU tee shell control was 40/40. Actual b293/a0989 native loaded
replay (run 52237846249, artifact 18025349487) was 80/80 per arm; fresh
b293/f95 (run 52537538824, receipt `9e706a882455ff9260d491703cdd5fccb8564a01`)
again passed 80/80 per arm under 40 workers, 30 CPU hogs and 4 CPUs. Both
used the original test/timeout and retained exact 588,895-byte output
SHA-256 `b2bc7d3f8b652d2ec96865b68ad8f80e22cca174abe1aed7889e242a747d590f`.
These are different products from the historical missing failing artifact;
the source-preserving non-recurrence is not a fix.

Only if original source-built product and reference identities are
recovered or exactly regenerated, perform one bounded, isolated diagnostic
cohort using the original fixture unchanged, same pinned binaries, recorded
affinity/load/CPU and no wider deadlines. Collect the original typed case
event, terminal status, stderr and exact output before changing anything;
separately retain input construction/FIFO reader rendezvous, actual
process-plan start/deadline/feed/drain/reap, returned poll flags and
descriptor classification, final length/hash/first mismatch, and native
worker spawn error/pending/active state. Stop at first actionable event;
compare the old versus corrected source on the same reference/fixture.
Without historical raw or a causally observed failing witness, keep HOLD;
do not schedule blind matrices or weaken the acceptance gate.

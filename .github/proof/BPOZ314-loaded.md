# BPOZ-314: loaded native replay, review draft

The historical December 2026 intermittent tee warn-nopipe failure recorded
under 6aa5a740 has not been erased. Prior 80/80 per runtime loaded result and
1/20 failure remain separate observations; the latest root diagnostic
5bd37c2f has 18 exact serial b293 passes but used a published Rust reference
and old 5ede candidate. This new experiment is specifically the frozen
b293 target of the review-pending reference refresh, not the current
canonical 6aa5a740 product or a proof that a rare race is impossible.

The actual unchanged identified test is the same contract on b293 (exact
Git blob 910a9984... plus all five imported/config blobs checked). It pipes
100,000 numbered lines through tee into a FIFO whose reader closed, uses
original 10-second in-test timeout and expects exact output file 588,895
bytes SHA b2bc7d3f8b652d2ec96865b68ad8f80e22cca174abe1aed7889e242a747d590f.
One dedicated native Linux x86-64 hosted job, original pinned b293 source
image, exact source-built verification archive 17962940897 and exact
native-feature ReleaseSafe a0989 graph-built candidate archive 18023654482.
Both full ZIP digests and all six product hashes authenticated. No
substituted publication, rebuilding, source edits or stripped products.

Ordinary uid1000 container; no network, added caps, host devices, sysctl,
or host process-affinity mutations. Restrict only the child container to
four of the host's explicitly available CPUs, verify affinity and any
visible cgroup quota. Insufficient CPU capacity is unavailable. Each of
four cohorts in reference/candidate/candidate/reference order starts
30 proof-owned busy-loop children and 40 simultaneously admitted runner
workers with unique TMPDIR, HOME and event log. 80 actual trials per arm,
same original test timeout. If any proof outer wall cap is hit, preserve
that failure; never reinterpret a timeout or change the unittest's limit.
Each hog is held alive throughout its cohort then stopped using its exact
child handle. All computation is on disposable hosted VM, not shared Dot.

Require exactly one original-ID passed terminal event and status0, exact
one retained output file with expected SHA/bytes per trial; capture raw
stdout/stderr, event streams, real elapsed wall and exact output hash for
every row, retain failed fixture regular files and nonregular inventory
without opening special files. Full matrix receipt requires 160 actual
rows and 80 per arm, 30 ready live load children each cohort. Genuine
failures are reported, not masked, and original evidence preserved.
Even 160/160 on this different exact target is not proof of historical
nonreproduction or performance equivalence. Findings guide the owner
whether to reproduce on canonical old6aa separately or investigate any
actual discrepancy on the current proposal.

Draft does not activate workflow. Activation branch proof/bpoz314-loaded-native.

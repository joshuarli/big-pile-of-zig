# BPOZ-314: native 40/30/4 loaded b293 replay

This supplements the [18 serial b293 passes](bpoz-314-b293-serial.md) with
one actual loaded native matrix on the frozen reference proposal. It does
not replace the historical 6aa5a740 qualification, assert the earlier
intermittent is fixed, or claim a rare race cannot occur.

Run 52237846249/job 161540221181, proof-only driver
4972b6028c79c9d44e461bc4a9ca827ad05912e4, independently verified artifact
18025349487 (254,812 bytes, ZIP SHA-256
277e62a792430a5412465771178e4bc930c7892d837462637e7b5884ae679076).
The run used the exact frozen candidate a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35
(tree5a03b1b766cc8b6379b568dc2dea16c69929cd17), native-feature ReleaseSafe
graph-built artifact18023654482, and source-built b2930301 Rust verification
archive17962940897. Both archive SHA and all six runtime product hashes are
in the retained [compact receipt](bpoz-314-b293-loaded.json), verified
against the actual binaries. The reference source checkout and the six
exact fixture source/import/config Git blobs were verified. Both original
runners executed the unchanged exact selected test and its original
10-second in-test timeout; no instrumentation or timeout relaxation.

Actual uid1000, native Linux x86-64 kernel 7.0.0-1024-azure, container
affinity CPUs0–3, cgroup cpu.max max100000. Each of the four ABBA cohorts
(reference,candidate,candidate,reference) admitted 40 synchronized
workers beside 30 separately ready/live proof-owned CPU hog processes.
No local shared-host load. Each trial had private TMPDIR/HOME and prepared
cache disabled.

| Arm | Actual passed / total | Exact output observations | Max loaded runner wall |
| --- | ---: | ---: | ---: |
| Source-built Rust b293 | 80/80 | 80/80 | 5.695 s |
| Frozen ZXSH a0989 | 80/80 | 80/80 | 5.660 s |

Every trial had status0, exactly one passed terminal event for
`core/tests/test-uu-tee.xsh::test_uu_tee_linux_only_pipe_error_warn_nopipe_3`,
and exactly one retained tee_file_out_a of 588,895 bytes / SHA-256
b2bc7d3f8b652d2ec96865b68ad8f80e22cca174abe1aed7889e242a747d590f.
Independently checked ZIP CRC, 160 unique all-actual result JSON rows and
raw terminal events, output sizes/hashes, cohort counts/affinity and raw
stdout/stderr presence. Compact row data and original receipt digest
beac462073d4f75e0ab2ef26e54e599038f06ee87f752347a364d27e9554972e
are retained in the adjacent JSON; raw per-case evidence remains in the
artifact. No failed row. Loaded times are descriptive only, not clean
hardware benchmarking.

Disposition: no recurrence on new b293 source/reference candidate with
the previously requested controlled 40/30/4 load. The older recorded
6aa5a740 race remains a distinct historical issue; owner/coordinator can
use this result after deciding the new pin, or request a separate old
canonical source-bound replay. No automatic ticket closure, reference
promotion or release.

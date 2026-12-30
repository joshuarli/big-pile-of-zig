# BPOZ-342: exact ending diagnostic, not the release gate

Threadripper is not required. One disposable native AMD64 Actions job tries the
exact original 300 ms/200 ms witness with the existing acf, f95, b293 and
distinct instrumented binaries. All four previously produced binaries are
SHA-256 pinned; the original script is checked against the original model. No
runtime, model, fixture image, deadline, release target or acceptance predicate
changes. The 24×5 predecessor used 16 workers and captured wrong status 0 on
acf and unarmed diagnostic, but every armed execution was correct. Those
correct traces do not establish the cause of the wrong rows.

The portable input artifact is prepared **before** trying cloud host admission.
It contains everything except a local native Docker engine and the exact
fixture image (already cached, or pulled from its digest automatically), and
contains no account tokens. On a quiet native AMD64 Linux host, verify the
downloaded archive via the adjacent SHA-256 file and extract; then run:

```sh
./bpoz342/run
```

No checkout, build, GitHub CLI, agent access, root invocation, altered sysctl,
or disabled seccomp is needed. Docker must already be available to the current
nonroot account under a local Unix endpoint. Pause unrelated work if possible.
The invocation checks the package manifest and all four hard-pinned binary
hashes, starts only one private container, never changes kernel settings, and
writes a checksum-paired `bpoz342-results-*.tar.gz` in the current directory
even on preflight refusal or failed probe. Send that archive and its checksum,
not credentials. No zero status means release. Status 3 is no wrong success
observed, 4 is quiet refusal/noisy window, 5 is wrong success observed, and
other nonzero status is infrastructure or trace refusal.

## Observation protocol

- Reserve one allowed logical CPU and observe its SMT siblings. Run the
  scheduler recorder on a separate physical core. Four one-second idle
  windows require <=5% busy on each reserved sibling, zero steal, and zero
  cgroup throttling. Reject absent topology, missing counters, no separate
  monitor core, or no admitted idle core. Linux guests cannot prove physical
  isolation, so say "observed quiet vCPU/SMT window", not exclusive hardware.
- Pin the launch thread and inherited product/child affinity. Validate actual
  inheritance with a subprocess in its own session and record each launch
  thread's affinity. Docker PID isolation encloses only the monitor/test
  runner and its owned descendants. Check/reap via the existing test runner;
  wait at most one second between cases for the observed namespace to drain.
  Never start a second specimen while an extra process is present.
- Run 64 serial rotating blocks of five unchanged-script arms, no retries or
  altered timing: acf, f95, Rust b293, diagnostic armed and the same diagnostic
  bytes unarmed. Check artifact hashes before and after. The monitor records
  one-second epochs from a separate core: per-CPU scheduler time/steal,
  loadavg, pressure, cgroup throttling and affinity. In-run admission
  requires <=25% selected CPU busy, <=10% idle siblings busy, no steal,
  no throttling, valid sample cadence and full coverage of the run.
- Retain every actual wait status, raw-byte stdout/stderr (hex), elapsed time,
  validated sealed armed trace, and any refusal. Stop on timeout, invalid trace,
  or a failure to drain, rather than replaying to find a passing sample. Host
  loads that violate the declared observation bounds are not quiet evidence,
  even if all rows match. Running 320 cases is diagnostic sampling, not the
  normal gate or proof of absence.
- A wrong acf result with no same-signature wrong armed result remains
  unexplained. A wrong armed trace can show a real timeout-first path
  after/at deadline or a predeadline TERM relay followed by expiry without
  a wait TERM. This is direct evidence for that armed occurrence, still not
  an assumption that the untouched acf instruction path is identical. Missing
  scope or signal timing does not get filled in from a correct run. Keep the
  incorrect status 0 a failure; release and production pin stay held.

# Native delegated-cgroup gate (BPOZ-320)

The portable `cpumax` paired cases and the two native XSH tests use an
ordinary directory. They check option parsing and cleanup, not CPU
enforcement. The following opt-in gate exercises actual cgroup v2 on a
native Linux x86-64 host with the pinned musl executables.

Prepare a **private, explicitly delegated** parent cgroup with its CPU
controller already enabled and no processes. Do not run the gate against
the system cgroup root or a shared production scope. The gate creates and
removes only its own child hierarchy and never changes the delegated
parent's controller settings or migrates another process.

```sh
python3 -I scripts/zxsh-cgroup-qualify.py \
  --delegated-root "$DELEGATED_CGROUP" \
  --reference "$XSH" --reference-receipt "$REFERENCE_JSON" \
  --candidate "$ZXSH" --candidate-receipt "$SELECTION_JSON"
```

Use the canonical reference's committed `reference.json` and exact
source-built Rust verification binary, plus an already qualifying Linux
selection receipt and its exact build candidate. The gate verifies the
identity of both products and records their digests. No release binary
substitutes for the native source reference.

The independent control first establishes uncapped CPU headroom and then
checks kernel throttle counters with a 20% quota. Only if both controls
succeed does the gate exercise actual Rust and Zig direct `run` and
`process.command_argv`/spawn. Each child verifies its membership in the
private scope, exact `cpu.max`, independent CPU and elapsed times, and
`cpu.stat` usage and throttling. The runner also requires scope cleanup.
The broad CPU ratio bounds accommodate scheduler noise; they are not a
performance benchmark.

Retain complete stdout/stderr, exit status, product receipts and native
host details. Exit 77 means needs_environment (including insufficient
delegation or headroom); it does not qualify the gate. A real runtime
failure after the independent control passed is a failure, not a skip.
Do not hide live scopes. No automatic cleanup may modify shared cgroups.

Initial development on the attached x86-64 host found no cgroup mount.
The classifier self-test and actual missing-delegation refusal pass, but
real enforcement remains unmeasured until the native gate runs. Keep the
ticket open.

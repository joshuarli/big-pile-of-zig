# Linux CPU quota validation pending

The draft code is commit `13689253c8a63ae0d6db384d1e55ea2e0ae000bb` on BPOZ base `e63695d546ac5562924754f48f72570dbc1bf633`. The Rust oracle is XSH `2c92eebef38921a7177569b86d12e3c5a4bd7936`. The Linux x86_64 cloud run matched all 16 selected cases, including the six original `--cpumax` cases. Its cgroup v2 mount was read-only. Both runtimes exited 3 with `EROFS` on positive quota setup. The ordinary-directory control checked the quota and child PID writes plus cleanup.

## Native acceptance

Use a Linux host with an existing writable cgroup v2 delegation that permits both runtimes to create a child scope, set `cpu.max`, move their child into it, and remove the scope. Check that the supplied directory is on a real `cgroup2` mount and has the CPU controller enabled for its children. Run both binaries as the same account in the same delegation. Build ZXSH with `./zig build zxsh-build --prefix .work/tmp/zxsh-build` and use the repository runner's pinned Rust verification build.

```sh
# Set these paths to the actual built reference and existing delegation.
export XSH_CGROUP_ROOT CGROUP_MOUNT
probe=docs/drafts/linux-cpumax/real-cgroup-control.xsh
"$rust_xsh" "$probe"
.work/tmp/zxsh-build/bin/zxsh "$probe"
```

Both runs must exit 0 and print `real cpu.max and child membership verified, scope removed`. The probe checks the kernel's unified membership path, reads `25000 100000` for a 25% limit, verifies the executing child PID in `cgroup.procs`, and checks that the scope is gone after the command returns. Set `CGROUP_MOUNT` to the cgroup v2 mount that corresponds to the path reported by `/proc/self/cgroup`.

Repeat the unchanged repository selection from the checkout root with `XSH_REPO` pointing to the Rust checkout. The runner uses each process's default cgroup lookup for these cases. The explicit override above is for the probe.

```sh
python3 -I scripts/zxsh-parity.py --candidate .work/tmp/zxsh-build/bin/zxsh \
  --case local/bpoz171-cpumax-run --case local/bpoz171-cpumax-text \
  --case local/bpoz171-cpumax-zero --case local/bpoz171-cpumax-dynamic \
  --case local/bpoz171-cpumax-options --case local/bpoz171-cpumax-dynamic-text \
  --case local/bpoz171-overlay-run --case local/bpoz171-overlay-text \
  --case local/bpoz171-status-success --case local/bpoz171-accept-timeout \
  --case local/bpoz222-cpumax --case local/bpoz222-cpumax-invalid \
  --case local/bpoz222-cpumax-type --case local/bpoz222-cpumax-negative \
  --case local/bpoz222-cpumax-dynamic-invalid --case local/bpoz222-argv-tail
```

Save the two probe logs and exit statuses, the paired receipt, mount details, host architecture, and both revisions. A paired authorization error is useful Linux error-path evidence. Successful execution of the kernel probe is required for quota acceptance.

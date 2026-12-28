# BPOZ-320 / BPOZ-325 admission follow-up

Read-only inspection, no live host operation. Native source witnesses remain
staged BPOZ-320 24c636b636ec49099acbcc93f8fd94475e4e4909 and BPOZ-325
c868d64c68fd21655bb4ceebe07a685c5bd93986.

Attached Linux cloud host: `/proc/self/mountinfo` has no cgroup filesystem,
`/proc/self/cgroup` is 0::/, /sys/fs/cgroup is absent; CapEff and CapBnd
zero, NoNewPrivs 1, self and PID 1 mount namespaces identical
mnt:[4026532518]. No local real delegated cgroup, private namespace or
mount/device capability. This is an admission refusal, not a parity result.

Existing native hosted qualification envelope at a0989daa uses
`--security-opt seccomp=unconfined`, `--cap-add=SYS_ADMIN`,
`--cap-add=NET_ADMIN`, apparmor unconfined and only source-read-only plus
output binds. There is no delegated cgroup parent, CPU-enabled private
empty parent, or explicit writable cgroup delegation in that driver.
It would be incorrect to infer delegated cgroup readiness, add cgroup
mount access, alter host/controller settings, create a shared parent, or
call a path under the container's own root a delegation.

BPOZ-325 requires an explicitly authorized private child mount namespace
distinct from PID1 and verified private propagation, existing effective
CAP_SYS_ADMIN, existing scratch and independent native utilities. Ordinary
container entrypoint/exec shares its PID1 mount namespace, so does not
satisfy that admission. Actual device metadata capability is separately
conditional; a caller with existing CAP_MKNOD is not proof of actual
permitted device policy. No generic privilege expansion or shared host
mount/device changes. A dedicated native host/operator-provided namespace
and private scratch are required; the existing isolated container could
only supply a child namespace after specific approval and real control,
not by skipping admission.

Both helpers bind exact canonical source-built Rust reference and actual
qualifying paired selection product. The running b293 proof is an isolated
pin proposal, not current canonical6aa5; a fresh a0989 selection receipt
may support a deliberately labeled experimental witness or later canonical
qualification, but cannot be substituted as current canonical by hand.
After actual reference agreement and owner's step5 decision, authenticate
selection receipt/source/artifact and reassess existing operator-authorized
native preconditions. Missing required environment remains explicit.

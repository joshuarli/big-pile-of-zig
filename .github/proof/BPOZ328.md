# BPOZ-328 one-job proof-only workflow

Staged independently from the default candidate qualification. Trigger only
upon coordinator approval by creating/updating `proof/zxsh-bpoz328-platform`.
The draft branch itself does not trigger any job. No other platform gate,
release, pin movement or host-level relaxation is included.

Inputs: exact BPOZ-328 preflight96656e0a; exact frozen XSH b2930301 source
and independently authenticated source Rust verification archive17962940897;
exact earlier candidate diagnostic source5ede5607/tree d5a3d6c, archived
experimental product triplet18023137733 with all three individual hashes
verified. The diagnostic product differs in bytes from the earlier native
candidate and inherits no result; this runs the actual unchanged witness
afresh under both products. The image matches the frozen source lock,
Dockerfile and Cargo.lock digests. The separate disposable container uses
the fleet's existing qualification-only cap/seccomp/AppArmor envelope,
private network/PID/mount namespaces, ordinary uid1000, read-only source
and product mounts, and a unique writable output directory. There is no
host sysctl, host namespace, device bind, Docker socket or privilege change
to the default proof. Exit77 records the explicit environment refusal.
A capable witness requires both actual selected case_finished events to
pass and both statuses to be zero, never a skip. Preserve all original raw
events/statuses/logs and exact identities. The historically failed
canonical 6aa5 outcome remains unchanged; these are b293 experimental
reference measurements only.

BPOZ-317 remains separate foundation88c source+same-mount observation,
not substituted by b293 products. BPOZ-325 still requires a qualifying
selection receipt for the actual same-pin candidate; BPOZ-320 requires
operator's prior private cgroup delegation. Neither receives a guessed
pass, a broadened fixture, or an automatic trigger.

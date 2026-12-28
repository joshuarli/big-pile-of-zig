# PID1 shutdown group-retention boundary: source-only hold

Pinned b29303014 `src/modules/unix.rs` blob
`507f9371b964290d5ec05798aefef50d3caccef8`, functions
`signal_process_group`, `process_group_exists`,
`reap_process_groups_until_timeout`, `shutdown_process_groups_native`;
frozen ZXSH evaluator a0989daa534cfb2faf99ebbcbb8dd8b12c4f9d35
blob `52217b7601a38eb3019f33b639be5fb0b649403d`, functions
`signalGroup` and `shutdownProcessGroups`.

Both implementations preserve ordered input, TERM phase then KILL phase,
group existence .SUCCESS/.PERM, first signal/wait error, and fallback to
leader only if group signal returns EPERM. Both parse every supplied
group before attempting any signal. There is a material divergence:

| Point | Pinned Rust | Current ZXSH |
| --- | --- | --- |
| Group validation | positive signed 32-bit range | same and independently rejects reserved PGID 1 before any signal |
| Each retention observation | reevaluate all original groups | reevaluate only surviving prior observed groups |
| Final report phase | final wait starts from original set | final wait starts from narrowed survivors |
| Disappeared group then same numeric name reappears | may re-admit on subsequent observation | never re-admits |

A purely hypothetical mock trace with group IDs A and B: initial probe says
A absent and B present; later probe says A present and B absent. Rust's
re-evaluation may report A while current ZXSH retains none. Numeric group
identity alone cannot distinguish the original owned group from a reused
group; re-admitting a previously absent group is not a safe parity fix.
Current ZXSH's reserved group and monotonic-retention safety must not be
weakened to make a model match. An actual implementation change needs a
separately defined identity/ownership contract and approved full native
supervisor qualification.

This packet records the precise difference and leaves current behavior
unchanged. No global wait, kill, signals, process setup, privilege, device
operation or mount was executed. The independently qualified mock-only
wait-event scheduler remains valid. Next safe code tranche is read-only
metadata tag inspection, not another global lifecycle implementation.

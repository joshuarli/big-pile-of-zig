proc state(dump: LinuxNetworkDump) -> Str { dump.state }
proc capability_count(privileges: LinuxPrivileges) -> Int { privileges.effective.len() }
proc transport_status(reply: LinuxSgIo) -> UInt { reply.status }

assert state({state: "complete", enumeration_succeeded: true, addresses: [], issues: [], links: [], routes: [], rules: []}) == "complete"
assert capability_count({ambient: [], bounding: [], effective: [1, 2], inheritable: [], last_capability: 40, no_new_privs: false, parent_death_signal: 0, permitted: [], securebits: []}) == 2
assert transport_status({data: b"", driver_status: 0, host_status: 0, resid: 0, sense: b"", status: 2}) == 2

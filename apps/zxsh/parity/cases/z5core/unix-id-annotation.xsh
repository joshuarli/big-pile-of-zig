let me: UnixId = unix.id()?
print "${me.uid == me.euid}"
let groups: List[UnixGroupId] = me.groups
print "${groups.len() >= 0}"

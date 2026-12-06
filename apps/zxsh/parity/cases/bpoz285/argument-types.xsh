let _ = user.by_uid("0")
let _ = group.lookup(0)
let _ = user.groups("root", primary_gid: "0")
let _ = unix.id(1)

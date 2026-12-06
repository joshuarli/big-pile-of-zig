let me = user.current()?
print "${me.name} ${me.uid} ${me.gid} ${me.home} ${me.shell}"
let again = user.by_uid(me.uid)?
let named = user.lookup(me.name)?
print "${again.name == me.name} ${named.uid == me.uid}"
let root = user.by_uid(0)?
print "${root.name} ${root.uid} ${root.gid} ${root.home} ${root.shell}"
print json.encode(user.groups(me.name)?)?
print json.encode(user.groups("root")?)?
print json.encode(user.groups(me.name, primary_gid: 0)?)?
print json.encode(user.groups(me.name, primary_gid: null)?)?
print json.encode(group.by_gid(0)?)?
print json.encode(group.by_gid(me.gid)?)?
print json.encode(group.lookup("wheel")?)?
print json.encode(group.current()?)?

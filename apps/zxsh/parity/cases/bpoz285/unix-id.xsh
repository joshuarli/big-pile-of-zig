let id = unix.id()?
print json.encode(id)?
assert id.groups[0].gid <= id.groups[id.groups.len() - 1].gid
print "${applet.current_euid() == id.euid} ${applet.current_euid()}"
print "${fs.umask()?}"

p"f".write("hello")
let s = fs.stat(p"f")?
print (f"{s.kind} {s.size} {s.nlink}")
fs.link(p"f", p"g")
print (fs.stat(p"f")?.nlink)
print (fs.stat(p"g")?.ino == s.ino)
p"f".chmod(0o640)
print (fs.stat(p"g")?.mode % 4096)
print (fs.stat(p"g")?.mode / 4096)
fs.mkfifo(p"pipe", 0o600)
print (fs.stat(p"pipe")?.kind)
p"link".symlink(to: p"f")
print (fs.stat(p"link")?.kind)
print (fs.stat(p"link", follow_symlinks: true)?.kind)
print (fs.stat(p".")?.kind)
match fs.stat(p"missing") {
  Ok(_) => print ("stat missing")
  Err(e) => print (f"stat: {e.message}")
}
match fs.stat(p"dangling-target", follow_symlinks: true) {
  Ok(_) => print ("stat dangling")
  Err(e) => print (f"stat: {e.message}")
}
match fs.link(p"f", p"g") {
  Ok(_) => print ("linked twice")
  Err(e) => print (f"link: {e.message}")
}
match fs.mkfifo(p"pipe", 0o600) {
  Ok(_) => print ("fifo twice")
  Err(e) => print (f"mkfifo: {e.message}")
}
match fs.mkfifo(p"pipe2", 0o10000) {
  Ok(_) => print ("fifo mode")
  Err(e) => print (f"mkfifo: {e.message}")
}

let root = fs.tempdir()?
defer root.close()
let dir = root.host_path()?
let good = fp"{dir}/good"
good.write("x")?
let bad = bytes.concat([dir.bytes(), b"/bad-\xff"]) as Path
let prefix = dir.display()
pure shown(message: Str, prefix: Str) -> Str { message.replace(prefix, with: "DIR") }
match bad.write(b"") {
  Ok(_) => print "write: done"
  Err(e) => print "write: ${e.errno ?? 0} ${shown(e.message, prefix)}"
}
match bad.write_atomic(b"") {
  Ok(_) => print "write_atomic: done"
  Err(e) => print "write_atomic: ${e.errno ?? 0} ${shown(e.message, prefix)}"
}
match bad.write(b"", mode: 0o600) {
  Ok(_) => print "write mode: done"
  Err(e) => print "write mode: ${e.errno ?? 0} ${shown(e.message, prefix)}"
}
match bad.mkdir() {
  Ok(_) => print "mkdir: done"
  Err(e) => print "mkdir: ${e.errno ?? 0} ${shown(e.message, prefix)}"
}
match bad.mkdir(parents: true) {
  Ok(_) => print "mkdir parents: done"
  Err(e) => print "mkdir parents: ${e.errno ?? 0} ${shown(e.message, prefix)}"
}
match bad.symlink(to: good) {
  Ok(_) => print "symlink: done"
  Err(e) => print "symlink: ${e.errno ?? 0} ${shown(e.message, prefix)}"
}
match good.rename(to: bad) {
  Ok(_) => print "rename: done"
  Err(e) => print "rename: ${e.errno ?? 0} ${shown(e.message, prefix)}"
}
match good.rename(to: bad, overwrite: false) {
  Ok(_) => print "rename keep: done"
  Err(e) => print "rename keep: ${e.errno ?? 0} ${shown(e.message, prefix)}"
}
match good.copy(to: bad) {
  Ok(_) => print "copy: done"
  Err(e) => print "copy: ${e.errno ?? 0} ${shown(e.message, prefix)}"
}
match bad.read_bytes() {
  Ok(_) => print "read: done"
  Err(e) => print "read: ${e.errno ?? 0} ${shown(e.message, prefix)}"
}

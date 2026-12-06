p"a".write("abc")
print (p"a".is_file()?)
print (p"a".is_symlink()?)
p"l".symlink(to: p"a")
print (p"l".is_symlink()?)
print (p"l".is_file()?)
print (p"l".readlink()?.display())
p"d".mkdir()
print (p"d".is_file()?)
match p"a".readlink() {
  Ok(_) => print ("read a link")
  Err(e) => print (f"readlink: {e.message}")
}
match p"missing".is_file() {
  Ok(found) => print (found)
  Err(e) => print (f"is_file: {e.message}")
}
match p"missing".is_symlink() {
  Ok(found) => print (found)
  Err(e) => print (f"is_symlink: {e.message}")
}
p"a".truncate(5)
print (p"a".read_bytes()?.len())
p"a".truncate(1)
print (p"a".read_text()?)
match p"a".truncate(-1) {
  Ok(_) => print ("negative")
  Err(e) => print (f"truncate: {e.message}")
}
match p"nowhere/a".truncate(0) {
  Ok(_) => print ("truncated")
  Err(e) => print (f"truncate: {e.message}")
}
p"a".copy(to: p"b")
print (p"b".read_text()?)
match p"a".copy(to: p"b") {
  Ok(_) => print ("copied twice")
  Err(e) => print (f"copy: {e.message}")
}
match p"d".copy(to: p"e") {
  Ok(_) => print ("copied dir")
  Err(e) => print (f"copy: {e.message}")
}
p"a".write("new")
p"a".copy(to: p"b", overwrite: true)
print (p"b".read_text()?)
p"b".rename(to: p"c")
print (p"b".exists()?)
match p"a".rename(to: p"c") {
  Ok(_) => print ("renamed over")
  Err(e) => print (f"rename: {e.message}")
}
p"a".rename(to: p"c", overwrite: true)
print (p"c".read_text()?)
p"c".chmod(0o600)
print (fs.stat(p"c")?.mode % 4096)
match p"c".chmod(0o20000) {
  Ok(_) => print ("mode")
  Err(e) => print (f"chmod: {e.message}")
}
match p"missing".chmod(0o600) {
  Ok(_) => print ("mode")
  Err(e) => print (f"chmod: {e.message}")
}
let m = p"c".metadata()?
print (f"{m.kind} {m.size} {m.name} {m.ext} {m.mode % 4096} {m.executable} {m.world_writable}")
print (m.path == fp"{fs.cwd()?}/c")
let lm = p"l".metadata()?
print (lm.kind)
match p"missing".metadata() {
  Ok(_) => print ("metadata")
  Err(e) => print (f"metadata: {e.message}")
}
p"c".remove()
p"c".remove()
match p"c".remove(missing_ok: false) {
  Ok(_) => print ("removed missing")
  Err(e) => print (f"remove: {e.message}")
}
p"d/e".write("x")
p"d".remove()
print (p"d".exists()?)
p"l".remove()
print (p"l".exists()?)

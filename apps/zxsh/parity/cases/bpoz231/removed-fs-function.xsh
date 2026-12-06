proc show(log: Path, names: List[Path], dest: Path) [fs, process, error] {
  print (fs.exists(log)?) ${fs.read_text(log)?}
  fs.copy(
    log,
    dest,
    overwrite: true,
  )
  fs.rename(log, to: dest)
  fs.rename(log, dest)
  fs.copy(log, dest)
}
fs.mkdir(p"x")
fs.exists(p"x")?
fs.chmod(p"x", 0o644)
fs.write_atomic(p"x", "t")
fs.read_text("x")?
let s = "x"
fs.remove(s)
fs.mkdir()
fs.copy(
  p"a",
  p"b",
)
let r = fs.exists(p"x")
print $r
let t = fs.read_text("x")?
print ${t.len()}
fs.remove("a$b")
let n = 3
fs.remove("x${n}")
fs.mkdir(p"x"); print "a"
fs.read_text(p"x")
fs.mkdir(1)
fs.remove(p"x") # trailing
fs.write(p"x", "t")

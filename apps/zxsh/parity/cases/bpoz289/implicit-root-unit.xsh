proc create(target: Path) [fs, error] {
  let root = fs.open_root(target.parent())?
  root.mkdir(target.components()[-1].require()?)
}
let directory = true
let made = if directory { create(p"./sub") } else { fs.mknod(p"file", "file", 0o600) }
print (made is Ok(_))
print (create(p"./sub") is Err(_))

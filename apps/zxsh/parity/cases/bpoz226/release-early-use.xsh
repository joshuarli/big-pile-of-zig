proc keep(root: FsRoot, closed: Result[Unit]) -> Result[Unit] { closed }
let root = fs.tempdir()?
assert keep(root: root, closed: root.close()) == Ok()

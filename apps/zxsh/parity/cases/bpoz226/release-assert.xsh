let root = fs.tempdir()?
assert root.close() == Ok()
let _ = root.exists(p".")

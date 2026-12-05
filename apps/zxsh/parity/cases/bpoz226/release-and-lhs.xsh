let root = fs.tempdir()?
assert root.close() == Ok() and true
let _ = root.exists(p".")

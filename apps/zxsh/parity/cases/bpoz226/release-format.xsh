let root = fs.tempdir()?
let _ = { closed: f"{root.close() == Ok()}", reused: root.exists(p".") }

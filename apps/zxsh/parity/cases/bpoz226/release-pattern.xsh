let root = fs.tempdir()?
let _ = { closed: root.close() is Ok(_), reused: root.exists(p".") }

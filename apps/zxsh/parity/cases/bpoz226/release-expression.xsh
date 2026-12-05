let root = fs.tempdir()?
let _ = { closed: root.close(), root }

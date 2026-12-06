let root = fs.tempdir()?
let _ = root.mkdir()?
let _ = root.mkdir(r"x", mode: "0o700")?
let _ = root.mkdir(r"x", recursive: true)?
let _ = root.mkdir(r"x", 0o700, true, 1)?
let meta: FsStat = 1

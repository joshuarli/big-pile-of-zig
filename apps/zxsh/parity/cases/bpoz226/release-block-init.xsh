let root = { fs.tempdir()? }
root.close()
let _ = root.exists(p".")

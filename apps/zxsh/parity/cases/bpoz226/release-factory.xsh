proc make_root() [fs, error] -> Result[FsRoot] { fs.tempdir() }
let root = make_root()?
root.close()
let _ = root.exists(p".")

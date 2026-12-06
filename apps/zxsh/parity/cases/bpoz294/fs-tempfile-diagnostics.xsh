let _ = fs.tempfile(p"x")?
let t = fs.tempfile()?
let _: Str = t.path
let _: Int = t.root
let _ = t.missing

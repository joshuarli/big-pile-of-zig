let root = fs.tempdir()?
let _ = match root.close() { Ok(_) => 0; Err(_) => 1 }
let _ = root.exists(p".")

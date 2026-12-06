{ let first = fs.tempdir()?; first.close()?; let _ = first.exists(p".") }
{ let second = fs.tempdir()?; second.close()?; let _ = second.exists(p".") }
let third = fs.tempdir()?
third.close()
let _ = third.exists(p".")

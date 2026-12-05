proc inspect() [fs, error] -> Result[Unit] {
  {
    let root = fs.tempdir()?
    root.close()?
    let _ = root.exists(p".")
  }
  Ok()
}

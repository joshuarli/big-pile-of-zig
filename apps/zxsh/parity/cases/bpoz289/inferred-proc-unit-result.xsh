proc create_directory(base: Path) [fs, error] {
  let root = fs.open_root(base)?
  root.mkdir(p"x")?
}

proc checked(base: Path) [fs, error] -> Result[Unit, Error] {
  create_directory(base)?
  Ok()
}

proc mismatch(base: Path) [fs, error] -> Result[Unit, Error] {
  let wrong: Int = create_directory(base)
  Ok()
}

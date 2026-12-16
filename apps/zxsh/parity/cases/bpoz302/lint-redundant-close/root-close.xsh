proc inspect(dir: Path) [fs, error] -> Result[Bool] {
  let root = fs.open_root(dir)?
  defer root.close()
  root.exists(p".")
}
print inspect(p".")?

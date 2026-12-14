proc make() [fs, error] -> Result[Path] {
  let root = fs.tempdir()?
  root.write(p"note", "x")?
  root.host_path()
}
let location = make()?
print (location.exists()?)

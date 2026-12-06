proc make() [fs, process, error] -> Result[Path] {
  let root = fs.tempdir()?
  let loc = root.host_path()?
  root.write(p"note", "x")?
  run /bin/mv $loc moved
  loc
}
let loc = make()?
print (loc.exists()?) (p"moved/note".exists()?)

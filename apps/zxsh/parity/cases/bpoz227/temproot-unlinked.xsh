proc make() [fs, process, error] -> Result[Path] {
  let root = fs.tempdir()?
  let loc = root.host_path()?
  run /bin/rm -rf $loc
  loc
}
let loc = make()?
print (loc.exists()?)

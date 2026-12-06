proc make() [fs, process, error] -> Result[Path] {
  let root = fs.tempdir()?
  let loc = root.host_path()?
  run /bin/mv $loc moved
  run /bin/mkdir $loc
  fp"{loc}/precious".write("data")?
  loc
}
let loc = make()?
print (fp"{loc}/precious".exists()?) (p"moved".exists()?)
loc.remove()?

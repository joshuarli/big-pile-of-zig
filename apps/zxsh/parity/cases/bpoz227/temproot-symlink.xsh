proc make() [fs, process, error] -> Result[Path] {
  let root = fs.tempdir()?
  let loc = root.host_path()?
  run /bin/mkdir other
  fp"other/precious".write("data")?
  run /bin/mv $loc moved
  run /bin/ln -s $(p"other".absolute()?) $loc
  loc
}
let loc = make()?
print (p"other/precious".exists()?) (p"moved".exists()?)

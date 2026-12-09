proc make() [fs, process, error] -> Result[Path] {
  let root = fs.tempdir()?
  let loc = root.host_path()?
  fp"{loc}/sub".mkdir()?
  fp"{loc}/sub/file".write("x")?
  fp"{loc}/sub".chmod(0o500)?
  fp"{loc}/locked".mkdir()?
  fp"{loc}/locked/inner".mkdir()?
  fp"{loc}/locked/inner/file".write("x")?
  fp"{loc}/locked".chmod(0o000)?
  loc
}
let loc = make()?
print (loc.exists()?)

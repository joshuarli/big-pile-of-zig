proc make() [fs, error] -> Result[Path] {
  let root = fs.tempdir()?
  let location = root.host_path()?
  fp"{location}/sub".mkdir()?
  fp"{location}/sub/file".write("x")?
  fp"{location}/sub".chmod(0o500)?
  location
}
let location = make()?
print (location.exists()?)
fp"{location}/sub".chmod(0o700)?

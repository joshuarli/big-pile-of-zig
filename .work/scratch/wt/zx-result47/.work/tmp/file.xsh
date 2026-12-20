let root = fs.tempdir()?
let path = root.host_path()?
let file = fp"{path}/bad"
file.write(b"line\n\xff")?
proc count(location: Path) [fs, error] -> Result[Int] {
  var count = 0
  for _ in location.lines()? { count += 1 }
  Ok(count)
}
if let Err(failure) = count(file) { print $failure.message }

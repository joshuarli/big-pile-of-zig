let root = fs.tempdir()?
let loc = root.host_path()?
run /bin/mv $loc moved
if let Err(error) = root.close() {
  print $error.message
}
print (loc.exists()?) (p"moved".exists()?)

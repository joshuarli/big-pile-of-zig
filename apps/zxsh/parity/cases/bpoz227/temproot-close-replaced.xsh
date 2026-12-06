let root = fs.tempdir()?
let loc = root.host_path()?
run /bin/mv $loc moved
run /bin/mkdir $loc
fp"{loc}/precious".write("data")?
if let Err(error) = root.close() {
  print $error.message
}
print (fp"{loc}/precious".exists()?) (p"moved".exists()?)
loc.remove()?

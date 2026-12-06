let root = fs.tempdir()?
let loc = root.host_path()?
root.write(p"note", "x")?
loc.chmod(0o500)?
if let Err(error) = root.close() {
  print $error.message
}
loc.chmod(0o700)?
print (fp"{loc}/note".exists()?)
fp"{loc}/note".remove()?
loc.remove()?

let base = fs.tempdir()?.host_path()?
let dest = fp"{base}/dest"
var outcome = "accepted"
match archive.extract(p"inputs/bad.tar.gz", dest, .Tar) {
  Ok(_) => outcome = "accepted"
  Err(.Corrupt {..}) => outcome = "corrupt"
  Err(_) => outcome = "other-error"
}
let exists = fp"{dest}".exists()?
let observed = f"{outcome}|{exists}"
p"effects/observed.txt".write(observed)
print $observed

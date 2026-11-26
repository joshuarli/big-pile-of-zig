let base = fs.tempdir()?.host_path()?
let dest = fp"{base}/dest"
var outcome = "accepted"
match archive.extract(p"inputs/many.tar", dest, .Tar, max_output: 10) {
  Ok(_) => outcome = "accepted"
  Err(.Limit {..}) => outcome = "limit"
  Err(_) => outcome = "other-error"
}
let exists = fp"{dest}".exists()?
let observed = f"{outcome}|{exists}"
p"effects/observed.txt".write(observed)
print $observed

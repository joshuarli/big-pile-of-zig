let base = fs.tempdir()?.host_path()?
var outcomes = ""
for name in ["parent", "absolute", "symlink"] {
  let dest = fp"{base}/{name}"
  var outcome = "accepted"
  match archive.extract(fp"inputs/{name}.tar", dest, .Tar) {
    Ok(_) => outcome = "accepted"
    Err(.Unsafe {..}) => outcome = "unsafe"
    Err(_) => outcome = "other-error"
  }
  outcomes = f"{outcomes}{name}:{outcome}|"
}
let escaped = fp"{base}/evil".exists()?
let observed = f"{outcomes}{escaped}"
p"effects/observed.txt".write(observed)
print $observed

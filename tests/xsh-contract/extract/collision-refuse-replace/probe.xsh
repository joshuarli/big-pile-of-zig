let base = fs.tempdir()?.host_path()?
let dest = fp"{base}/dest"
fp"{dest}/dir".mkdir()
fp"{dest}/dir/a.txt".write("stale")
var first = "accepted"
match archive.extract(p"inputs/pkg.tar", dest, .Tar) {
  Ok(_) => first = "accepted"
  Err(.Collision {..}) => first = "collision"
  Err(_) => first = "other-error"
}
let stale = (fp"{dest}/dir/a.txt".read_text()?).trim()
archive.extract(p"inputs/pkg.tar", dest, .Tar, collision: .Replace)
let fresh = (fp"{dest}/dir/a.txt".read_text()?).trim()
let observed = f"{first}|{stale}|{fresh}"
p"effects/observed.txt".write(observed)
print $observed

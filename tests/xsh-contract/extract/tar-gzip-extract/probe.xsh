let base = fs.tempdir()?.host_path()?
let dest = fp"{base}/dest"
archive.extract(p"inputs/pkg.tar.gz", dest, .Tar)
let a = (fp"{dest}/dir/a.txt".read_text()?).trim()
let other = (fp"{dest}/dir/other.txt".read_text()?).trim()
let target = fp"{dest}/link".readlink()?.display()
let mode = fp"{dest}/dir/a.txt".metadata()?.mode % 512
var staged = 0
for entry in fs.children(base)? {
  if entry.name.starts_with(".xsh-extract-") { staged += 1 }
}
let observed = f"{a}|{other}|{target}|{mode}|{staged}"
p"effects/observed.txt".write(observed)
print $observed

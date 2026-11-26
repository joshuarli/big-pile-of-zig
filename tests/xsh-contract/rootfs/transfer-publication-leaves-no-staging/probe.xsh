let root = fs.tempdir()?
let base = root.host_path()?
fp"{base}/source".write("new bytes")
fp"{base}/destination".write("old bytes")
let published = fs.copy_file(fp"{base}/source", fp"{base}/destination", overwrite: true) is Ok(_)
let after = fp"{base}/destination".read_text()?
var staged = 0
for entry in fs.children(base)? {
  if entry.name.starts_with(".fdu-quarantine-v2-") or entry.name.starts_with(".tmp-") {
    staged += 1
  }
}
p"effects/observed.txt".write(f"{published}\n{after}\n{staged}\n")
print $published
print $after
print $staged
